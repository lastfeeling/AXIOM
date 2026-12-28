package app.mifan.client.vpn

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Process
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Multi-process IPC & atomic file state coordinator between the main Flutter UI process
 * (`app.mifan.client`) and the isolated `:vpn` background process (`app.mifan.client:vpn`).
 *
 * Ensures that when the user closes or swipes away `MainActivity`, the main UI process
 * (Flutter Engine + Impeller + Dart VM, ~65-90 MB RAM) can exit completely while `:vpn`
 * continues tunneling with zero interruption, and seamlessly re-hydrates when reopened.
 */
object AxiomVpnIpc {
    const val ACTION_VPN_STATE_CHANGED = "app.mifan.client.vpn.ACTION_VPN_STATE_CHANGED"

    const val EXTRA_STATE = "state"
    const val EXTRA_MESSAGE = "message"
    const val EXTRA_NODE_NAME = "nodeName"
    const val EXTRA_CLASH_PORT = "clashApiPort"
    const val EXTRA_CLASH_SECRET = "clashSecret"
    const val EXTRA_MIXED_PORT = "mixedPort"
    const val EXTRA_PROBE_PORT = "probePort"
    const val EXTRA_GROUP_ID = "groupId"

    private const val RUNTIME_STATE_FILE = "vpn_runtime_state.json"
    private const val STAGED_CONFIG_FILE = "staged_vpn_config.json"
    private const val RECENT_LOGS_FILE = "vpn_recent_logs.json"
    private const val L10N_FILE = "axiom_native_l10n.json"
    private const val TAILSCALE_AUTH_URL_FILE = "tailscale_auth_url.txt"

    data class VpnRuntimeSession(
        val state: String = "disconnected",
        val message: String = "",
        val vpnPid: Int = 0,
        val nodeName: String = "AXIOM",
        val clashApiPort: Int = 0,
        val clashSecret: String = "",
        val mixedPort: Int = 10808,
        val probePort: Int = 0,
        val groupId: String = "",
        val updatedAt: Long = 0L,
    ) {
        fun toChannelMap(): Map<String, Any> = mapOf(
            "state" to state,
            "message" to message,
            "nodeName" to nodeName,
            "clashApiPort" to clashApiPort,
            "clashSecret" to clashSecret,
            "mixedPort" to mixedPort,
            "probePort" to probePort,
            "groupId" to groupId,
        )
    }

    /**
     * Stages potentially large compiled `sing-box` JSON on disk before calling
     * `startForegroundService`, avoiding Android 1 MB Binder `TransactionTooLargeException`.
     */
    fun stageLaunchConfig(context: Context, configJson: String) {
        writeTextAtomically(File(context.applicationContext.filesDir, STAGED_CONFIG_FILE), configJson)
    }

    fun consumeStagedLaunchConfig(context: Context): String? {
        return runCatching {
            val file = File(context.applicationContext.filesDir, STAGED_CONFIG_FILE)
            if (!file.exists()) return null
            val txt = file.readText(Charsets.UTF_8)
            runCatching { file.delete() }
            txt.takeIf { it.isNotBlank() }
        }.getOrNull()
    }

    /**
     * Called from `:vpn` (`MifanVpnService`) whenever tunnel state changes.
     * Atomically persists session state and sends an explicit package-scoped broadcast.
     */
    fun publishStateFromVpnProcess(
        context: Context,
        state: String,
        message: String?,
        nodeName: String,
        clashApiPort: Int,
        clashSecret: String,
        mixedPort: Int,
        probePort: Int,
        groupId: String,
    ) {
        val appCtx = context.applicationContext
        val pid = if (state == "disconnected") 0 else Process.myPid()
        val obj = JSONObject().apply {
            put("state", state)
            put("message", message ?: "")
            put("vpnPid", pid)
            put("nodeName", nodeName)
            put("clashApiPort", clashApiPort)
            put("clashSecret", clashSecret)
            put("mixedPort", mixedPort)
            put("probePort", probePort)
            put("groupId", groupId)
            put("updatedAt", System.currentTimeMillis())
        }
        writeTextAtomically(File(appCtx.filesDir, RUNTIME_STATE_FILE), obj.toString())

        val bcast = Intent(ACTION_VPN_STATE_CHANGED).apply {
            setPackage(appCtx.packageName)
            putExtra(EXTRA_STATE, state)
            putExtra(EXTRA_MESSAGE, message ?: "")
            putExtra(EXTRA_NODE_NAME, nodeName)
            putExtra(EXTRA_CLASH_PORT, clashApiPort)
            putExtra(EXTRA_CLASH_SECRET, clashSecret)
            putExtra(EXTRA_MIXED_PORT, mixedPort)
            putExtra(EXTRA_PROBE_PORT, probePort)
            putExtra(EXTRA_GROUP_ID, groupId)
        }
        runCatching { appCtx.sendBroadcast(bcast) }
    }

    /**
     * Reads the cross-process runtime state and verifies that the `:vpn` process is
     * genuinely alive when state claims `"connected"` or `"connecting"`.
     * Prevents stale `"connected"` UI if `:vpn` was ever force-stopped by the OS.
     */
    fun readVerifiedSession(context: Context): VpnRuntimeSession {
        val appCtx = context.applicationContext
        val file = File(appCtx.filesDir, RUNTIME_STATE_FILE)
        val parsed = runCatching {
            if (!file.exists()) return@runCatching null
            val raw = file.readText(Charsets.UTF_8)
            if (raw.isBlank()) return@runCatching null
            val obj = JSONObject(raw)
            VpnRuntimeSession(
                state = obj.optString("state", "disconnected"),
                message = obj.optString("message", ""),
                vpnPid = obj.optInt("vpnPid", 0),
                nodeName = obj.optString("nodeName", "AXIOM"),
                clashApiPort = obj.optInt("clashApiPort", 0),
                clashSecret = obj.optString("clashSecret", ""),
                mixedPort = obj.optInt("mixedPort", 10808),
                probePort = obj.optInt("probePort", 0),
                groupId = obj.optString("groupId", ""),
                updatedAt = obj.optLong("updatedAt", 0L),
            )
        }.getOrNull() ?: return VpnRuntimeSession()

        if (parsed.state == "connected" || parsed.state == "connecting") {
            if (!isVpnProcessAlive(appCtx, parsed.vpnPid)) {
                val reset = VpnRuntimeSession(state = "disconnected")
                runCatching {
                    val obj = JSONObject().apply {
                        put("state", "disconnected")
                        put("vpnPid", 0)
                        put("updatedAt", System.currentTimeMillis())
                    }
                    writeTextAtomically(file, obj.toString())
                }
                return reset
            }
        }
        return parsed
    }

    private fun isVpnProcessAlive(context: Context, expectedPid: Int): Boolean {
        return runCatching {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                ?: return@runCatching true
            val procs = am.runningAppProcesses ?: return@runCatching true
            val targetName = "${context.packageName}:vpn"
            procs.any { p ->
                p.processName == targetName && (expectedPid <= 0 || p.pid == expectedPid)
            }
        }.getOrDefault(true)
    }

    // ==================== Cross-Process Recent Failure Logs ====================

    fun saveRecentVpnLogs(context: Context, entries: List<Triple<Long, String, String>>) {
        runCatching {
            val arr = JSONArray()
            for ((ts, level, msg) in entries) {
                arr.put(
                    JSONObject().apply {
                        put("ts", ts)
                        put("level", level)
                        put("message", msg)
                    }
                )
            }
            writeTextAtomically(
                File(context.applicationContext.filesDir, RECENT_LOGS_FILE),
                arr.toString()
            )
        }
    }

    fun clearRecentVpnLogs(context: Context) {
        runCatching {
            File(context.applicationContext.filesDir, RECENT_LOGS_FILE).delete()
        }
    }

    fun readRecentVpnLogs(context: Context): List<Map<String, Any>> {
        return runCatching {
            val file = File(context.applicationContext.filesDir, RECENT_LOGS_FILE)
            if (!file.exists()) return emptyList()
            val raw = file.readText(Charsets.UTF_8)
            if (raw.isBlank()) return emptyList()
            val arr = JSONArray(raw)
            val out = ArrayList<Map<String, Any>>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val msg = obj.optString("message", "")
                if (msg.isNotBlank()) {
                    out.add(
                        mapOf(
                            "ts" to obj.optLong("ts", System.currentTimeMillis()),
                            "level" to obj.optString("level", "warn"),
                            "message" to msg,
                        )
                    )
                }
            }
            out
        }.getOrDefault(emptyList())
    }

    // ==================== Cross-Process Tailscale Auth & Identity ====================

    fun publishTailscaleAuthUrl(context: Context, authUrl: String?) {
        val appCtx = context.applicationContext
        val file = File(appCtx.filesDir, TAILSCALE_AUTH_URL_FILE)
        val cleaned = authUrl?.trim() ?: ""
        if (cleaned.isEmpty()) {
            runCatching { file.delete() }
        } else {
            writeTextAtomically(file, cleaned)
        }
        val bcast = Intent(ACTION_VPN_STATE_CHANGED).apply {
            setPackage(appCtx.packageName)
            putExtra(EXTRA_STATE, "tailscale_auth")
            putExtra(EXTRA_MESSAGE, cleaned)
        }
        runCatching { appCtx.sendBroadcast(bcast) }
    }

    fun readTailscaleAuthUrl(context: Context): String? {
        return runCatching {
            val file = File(context.applicationContext.filesDir, TAILSCALE_AUTH_URL_FILE)
            if (!file.exists()) return null
            file.readText(Charsets.UTF_8).trim().takeIf { it.isNotEmpty() }
        }.getOrNull()
    }

    fun clearTailscaleStateDir(context: Context): Boolean {
        val appCtx = context.applicationContext
        runCatching { File(appCtx.filesDir, TAILSCALE_AUTH_URL_FILE).delete() }
        val workingTs = File(appCtx.filesDir, "singbox/working/tailscale")
        val rootTs = File(appCtx.filesDir, "tailscale")
        val ok1 = runCatching {
            if (workingTs.exists()) workingTs.deleteRecursively() else true
        }.getOrDefault(false)
        val ok2 = runCatching {
            if (rootTs.exists()) rootTs.deleteRecursively() else true
        }.getOrDefault(false)
        return ok1 && ok2
    }

    // ==================== Cross-Process Atomic L10n File ====================

    fun writeL10nJson(context: Context, jsonText: String) {
        writeTextAtomically(File(context.applicationContext.filesDir, L10N_FILE), jsonText)
    }

    fun readL10nJson(context: Context): JSONObject? {
        return runCatching {
            val file = File(context.applicationContext.filesDir, L10N_FILE)
            if (!file.exists()) return null
            val raw = file.readText(Charsets.UTF_8)
            if (raw.isBlank()) null else JSONObject(raw)
        }.getOrNull()
    }

    private fun writeTextAtomically(target: File, content: String) {
        runCatching {
            target.parentFile?.mkdirs()
            val tmp = File(target.parentFile, "${target.name}.tmp.${Process.myPid()}")
            tmp.writeText(content, Charsets.UTF_8)
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
        }
    }
}
