package app.mifan.client.vpn

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.core.content.ContextCompat
import app.mifan.client.MainActivity
import org.json.JSONObject

/**
 * Persisted localized labels synced from Flutter (`AppI18n`) via atomic JSON file
 * so both the main process (`AxiomTileService`) and the isolated `:vpn` process
 * (`MifanVpnService`) render notifications and Quick Settings tiles in the active
 * app language without `SharedPreferences` multi-process cache staleness.
 */
object AxiomNativeL10n {
    private const val LEGACY_PREFS_NAME = "axiom_native_l10n"

    data class Labels(
        val vpnActive: String = "VPN Active",
        val disconnect: String = "Disconnect",
        val connecting: String = "Establishing encrypted tunnel...",
        val totalPrefix: String = "Total",
        val channelName: String = "AXIOM Tunnel Status",
        val channelDesc: String = "Displays active proxy node and live throughput",
        val tileLabel: String = "AXIOM",
        val tileDisconnected: String = "Disconnected",
        val tileConnecting: String = "Connecting...",
        val tileConnected: String = "Connected",
    )

    @Volatile
    private var cached: Labels? = null

    fun get(context: Context): Labels {
        cached?.let { return it }
        return reload(context)
    }

    fun reload(context: Context): Labels {
        val json = AxiomVpnIpc.readL10nJson(context)
        val loaded = if (json != null) {
            Labels(
                vpnActive = json.optString("vpnActive").takeIf { it.isNotBlank() } ?: "VPN Active",
                disconnect = json.optString("disconnect").takeIf { it.isNotBlank() } ?: "Disconnect",
                connecting = json.optString("connecting").takeIf { it.isNotBlank() }
                    ?: "Establishing encrypted tunnel...",
                totalPrefix = json.optString("totalPrefix").takeIf { it.isNotBlank() } ?: "Total",
                channelName = json.optString("channelName").takeIf { it.isNotBlank() }
                    ?: "AXIOM Tunnel Status",
                channelDesc = json.optString("channelDesc").takeIf { it.isNotBlank() }
                    ?: "Displays active proxy node and live throughput",
                tileLabel = json.optString("tileLabel").takeIf { it.isNotBlank() } ?: "AXIOM",
                tileDisconnected = json.optString("tileDisconnected").takeIf { it.isNotBlank() }
                    ?: "Disconnected",
                tileConnecting = json.optString("tileConnecting").takeIf { it.isNotBlank() }
                    ?: "Connecting...",
                tileConnected = json.optString("tileConnected").takeIf { it.isNotBlank() }
                    ?: "Connected",
            )
        } else {
            val prefs = context.applicationContext
                .getSharedPreferences(LEGACY_PREFS_NAME, Context.MODE_PRIVATE)
            Labels(
                vpnActive = prefs.getString("vpnActive", null)?.takeIf { it.isNotBlank() } ?: "VPN Active",
                disconnect = prefs.getString("disconnect", null)?.takeIf { it.isNotBlank() } ?: "Disconnect",
                connecting = prefs.getString("connecting", null)?.takeIf { it.isNotBlank() }
                    ?: "Establishing encrypted tunnel...",
                totalPrefix = prefs.getString("totalPrefix", null)?.takeIf { it.isNotBlank() } ?: "Total",
                channelName = prefs.getString("channelName", null)?.takeIf { it.isNotBlank() }
                    ?: "AXIOM Tunnel Status",
                channelDesc = prefs.getString("channelDesc", null)?.takeIf { it.isNotBlank() }
                    ?: "Displays active proxy node and live throughput",
                tileLabel = prefs.getString("tileLabel", null)?.takeIf { it.isNotBlank() } ?: "AXIOM",
                tileDisconnected = prefs.getString("tileDisconnected", null)?.takeIf { it.isNotBlank() }
                    ?: "Disconnected",
                tileConnecting = prefs.getString("tileConnecting", null)?.takeIf { it.isNotBlank() }
                    ?: "Connecting...",
                tileConnected = prefs.getString("tileConnected", null)?.takeIf { it.isNotBlank() }
                    ?: "Connected",
            )
        }
        cached = loaded
        return loaded
    }

    fun save(context: Context, map: Map<String, Any?>) {
        val prev = get(context)
        fun pick(key: String, fallback: String): String =
            (map[key] as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: fallback

        val next = Labels(
            vpnActive = pick("vpnActive", prev.vpnActive),
            disconnect = pick("disconnect", prev.disconnect),
            connecting = pick("connecting", prev.connecting),
            totalPrefix = pick("totalPrefix", prev.totalPrefix),
            channelName = pick("channelName", prev.channelName),
            channelDesc = pick("channelDesc", prev.channelDesc),
            tileLabel = pick("tileLabel", prev.tileLabel),
            tileDisconnected = pick("tileDisconnected", prev.tileDisconnected),
            tileConnecting = pick("tileConnecting", prev.tileConnecting),
            tileConnected = pick("tileConnected", prev.tileConnected),
        )
        cached = next
        val obj = JSONObject().apply {
            put("vpnActive", next.vpnActive)
            put("disconnect", next.disconnect)
            put("connecting", next.connecting)
            put("totalPrefix", next.totalPrefix)
            put("channelName", next.channelName)
            put("channelDesc", next.channelDesc)
            put("tileLabel", next.tileLabel)
            put("tileDisconnected", next.tileDisconnected)
            put("tileConnecting", next.tileConnecting)
            put("tileConnected", next.tileConnected)
        }
        AxiomVpnIpc.writeL10nJson(context, obj.toString())
    }
}

/**
 * Android Quick Settings tile allowing one-tap VPN toggle directly from the
 * system shade without opening the Flutter UI.
 */
class AxiomTileService : TileService() {

    companion object {
        fun requestUpdate(context: Context) {
            runCatching {
                requestListeningState(
                    context.applicationContext,
                    ComponentName(context.applicationContext, AxiomTileService::class.java)
                )
            }
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        AxiomNativeL10n.reload(this)
        syncTileState()
    }

    override fun onClick() {
        super.onClick()
        val labels = AxiomNativeL10n.reload(this)
        val session = AxiomVpnIpc.readVerifiedSession(this)
        if (session.state == "connected" || session.state == "connecting") {
            val stopIntent = Intent(this, MifanVpnService::class.java).apply {
                action = MifanVpnService.ACTION_STOP
            }
            runCatching { startService(stopIntent) }
            updateTileAppearance(
                tileState = Tile.STATE_INACTIVE,
                subtitle = labels.tileDisconnected
            )
            return
        }

        // Start directly using the saved session snapshot when VPN permission is already granted
        val needsConsent = VpnService.prepare(this) != null
        if (!needsConsent && MifanVpnService.hasSavedSession(this)) {
            val startIntent = Intent(this, MifanVpnService::class.java).apply {
                action = MifanVpnService.ACTION_START
            }
            runCatching { ContextCompat.startForegroundService(this, startIntent) }
            updateTileAppearance(
                tileState = Tile.STATE_ACTIVE,
                subtitle = labels.tileConnecting
            )
            return
        }

        // Otherwise open AXIOM so the user can grant VPN consent or pick a node
        openMainActivity()
    }

    private fun syncTileState() {
        val labels = AxiomNativeL10n.get(this)
        val session = AxiomVpnIpc.readVerifiedSession(this)
        when (session.state) {
            "connected" -> {
                val node = session.nodeName.takeIf { it.isNotBlank() && it != "AXIOM" }
                updateTileAppearance(
                    tileState = Tile.STATE_ACTIVE,
                    subtitle = node ?: labels.tileConnected
                )
            }
            "connecting" -> {
                updateTileAppearance(
                    tileState = Tile.STATE_ACTIVE,
                    subtitle = labels.tileConnecting
                )
            }
            else -> {
                updateTileAppearance(
                    tileState = Tile.STATE_INACTIVE,
                    subtitle = labels.tileDisconnected
                )
            }
        }
    }

    private fun updateTileAppearance(tileState: Int, subtitle: String) {
        val tile = qsTile ?: return
        val labels = AxiomNativeL10n.get(this)
        tile.state = tileState
        tile.label = labels.tileLabel
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = subtitle
        }
        tile.updateTile()
    }

    private fun openMainActivity() {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pi = PendingIntent.getActivity(
                this,
                2409,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            runCatching { startActivityAndCollapse(pi) }
        } else {
            @Suppress("DEPRECATION")
            runCatching { startActivityAndCollapse(launchIntent) }
        }
    }
}
