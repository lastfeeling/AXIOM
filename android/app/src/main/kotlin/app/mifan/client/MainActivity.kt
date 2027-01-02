package app.mifan.client

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import app.mifan.client.vpn.AxiomLocalResolver
import app.mifan.client.vpn.AxiomNativeL10n
import app.mifan.client.vpn.AxiomNetworkMonitor
import app.mifan.client.vpn.AxiomPlatformHelper
import app.mifan.client.vpn.AxiomTileService
import app.mifan.client.vpn.AxiomVpnIpc
import app.mifan.client.vpn.MifanVpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification as LibboxNotification
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "AxiomMainActivity"
        private const val METHOD_CHANNEL = "app.mifan.client/vpn_control"
        private const val EVENT_CHANNEL = "app.mifan.client/vpn_status"
        private const val VPN_PERMISSION_REQUEST_CODE = 2401
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 2402
        private const val EXPORT_BACKUP_REQUEST_CODE = 2403
        private const val IMPORT_BACKUP_REQUEST_CODE = 2404
        private const val PICK_PROFILE_REQUEST_CODE = 2405
        private val SUPPORTED_DEEP_LINK_SCHEMES = setOf("clash", "clashmeta", "sing-box", "axiom")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    private var eventSink: EventChannel.EventSink? = null
    private var pendingStartArgs: Map<String, Any?>? = null
    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingDeepLink: String? = null
    private var pendingExportContent: String? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private var pendingProfilePickResult: MethodChannel.Result? = null

    @Volatile
    private var ephemeralTestServer: CommandServer? = null

    @Volatile
    private var vpnStateReceiverRegistered = false

    @Volatile
    private var physicalNetworkObserverRegistered = false

    private val physicalNetworkChangeCallback: (Map<String, Any>) -> Unit = { snapshot ->
        mainHandler.post {
            eventSink?.success(
                mapOf(
                    "state" to "network_changed",
                    "snapshot" to snapshot
                )
            )
        }
    }

    private fun registerPhysicalNetworkObserver() {
        if (physicalNetworkObserverRegistered) return
        physicalNetworkObserverRegistered = true
        AxiomNetworkMonitor.addPhysicalChangeCallback(physicalNetworkChangeCallback)
        AxiomNetworkMonitor.start(applicationContext)
    }

    private fun unregisterPhysicalNetworkObserver() {
        if (!physicalNetworkObserverRegistered) return
        physicalNetworkObserverRegistered = false
        AxiomNetworkMonitor.removePhysicalChangeCallback(physicalNetworkChangeCallback)
        AxiomNetworkMonitor.stop()
    }

    private val vpnStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != AxiomVpnIpc.ACTION_VPN_STATE_CHANGED) return
            val state = intent.getStringExtra(AxiomVpnIpc.EXTRA_STATE) ?: return
            val message = intent.getStringExtra(AxiomVpnIpc.EXTRA_MESSAGE) ?: ""
            mainHandler.post {
                eventSink?.success(
                    mapOf("state" to state, "message" to message)
                )
            }
        }
    }

    private fun registerVpnStateReceiver() {
        if (vpnStateReceiverRegistered) return
        val filter = IntentFilter(AxiomVpnIpc.ACTION_VPN_STATE_CHANGED)
        ContextCompat.registerReceiver(
            this,
            vpnStateReceiver,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        vpnStateReceiverRegistered = true
    }

    private fun unregisterVpnStateReceiver() {
        if (!vpnStateReceiverRegistered) return
        vpnStateReceiverRegistered = false
        runCatching { unregisterReceiver(vpnStateReceiver) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSupportedDeepLink(intent)?.let { pendingDeepLink = it }
        ensureNotificationPermission()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractSupportedDeepLink(intent)?.let { link ->
            val sink = eventSink
            if (sink != null) {
                mainHandler.post {
                    sink.success(mapOf("state" to "deep_link", "message" to link))
                }
            } else {
                pendingDeepLink = link
            }
        }
    }

    private fun extractSupportedDeepLink(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (!SUPPORTED_DEEP_LINK_SCHEMES.contains(scheme)) return null
        return intent.dataString
    }

    private fun ensureNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    NOTIFICATION_PERMISSION_REQUEST_CODE
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        ensureNotificationPermission()
                        handleStartVpn(call, result)
                    }
                    "stopVpn" -> {
                        val intent = Intent(this, MifanVpnService::class.java).apply {
                            action = MifanVpnService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(null)
                    }
                    "getVpnState" -> {
                        result.success(AxiomVpnIpc.readVerifiedSession(this).state)
                    }
                    "getVpnSession" -> {
                        result.success(AxiomVpnIpc.readVerifiedSession(this).toChannelMap())
                    }
                    "getPhysicalNetworkSnapshot" -> {
                        result.success(AxiomNetworkMonitor.queryPhysicalNetworkSnapshot(this))
                    }
                    "getRecentVpnLogs" -> {
                        ioExecutor.execute {
                            val logs = AxiomVpnIpc.readRecentVpnLogs(applicationContext)
                            mainHandler.post { result.success(logs) }
                        }
                    }
                    "getAppIcon" -> {
                        val pkg = call.argument<String>("packageName")?.trim() ?: ""
                        if (pkg.isEmpty()) {
                            result.success(null)
                        } else {
                            ioExecutor.execute {
                                val bytes = try {
                                    drawableToPngBytes(packageManager.getApplicationIcon(pkg))
                                } catch (_: Throwable) {
                                    null
                                }
                                mainHandler.post { result.success(bytes) }
                            }
                        }
                    }
                    "getAppInfo" -> {
                        val pkg = call.argument<String>("packageName")?.trim() ?: ""
                        if (pkg.isEmpty()) {
                            result.success(null)
                        } else {
                            ioExecutor.execute {
                                val info = try {
                                    val ai = packageManager.getApplicationInfo(pkg, 0)
                                    val label = runCatching {
                                        packageManager.getApplicationLabel(ai)?.toString()?.trim()
                                    }.getOrNull()
                                    val bytes = runCatching {
                                        drawableToPngBytes(packageManager.getApplicationIcon(ai))
                                    }.getOrNull()
                                    hashMapOf<String, Any?>(
                                        "label" to (if (!label.isNullOrEmpty()) label else pkg),
                                        "iconBytes" to bytes,
                                    )
                                } catch (_: Throwable) {
                                    null
                                }
                                mainHandler.post { result.success(info) }
                            }
                        }
                    }
                    "isLibboxAvailable" -> result.success(MifanVpnService.isLibboxAvailable())
                    "updateNotificationTraffic" -> {
                        val speed = call.argument<String>("speedText") ?: ""
                        val total = call.argument<String>("totalText") ?: ""
                        val nodeName = call.argument<String>("nodeDisplayName")
                        if (AxiomVpnIpc.readVerifiedSession(this).state == "connected") {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_TRAFFIC
                                putExtra(MifanVpnService.EXTRA_SPEED_TEXT, speed)
                                putExtra(MifanVpnService.EXTRA_TOTAL_TEXT, total)
                                if (!nodeName.isNullOrBlank()) {
                                    putExtra(MifanVpnService.EXTRA_NODE_NAME, nodeName)
                                }
                            }
                            runCatching { startService(intent) }
                        }
                        result.success(null)
                    }
                    "updateActiveNodeName" -> {
                        val nodeName = call.argument<String>("nodeDisplayName") ?: ""
                        if (AxiomVpnIpc.readVerifiedSession(this).state == "connected" && nodeName.isNotBlank()) {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_NODE
                                putExtra(MifanVpnService.EXTRA_NODE_NAME, nodeName)
                            }
                            runCatching { startService(intent) }
                        }
                        result.success(null)
                    }
                    "updateNativeL10n" -> {
                        @Suppress("UNCHECKED_CAST")
                        val labels = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                        AxiomNativeL10n.save(applicationContext, labels)
                        AxiomTileService.requestUpdate(applicationContext)
                        if (AxiomVpnIpc.readVerifiedSession(this).state == "connected") {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_L10N
                            }
                            runCatching { startService(intent) }
                        }
                        result.success(null)
                    }
                    "startEphemeralCore" -> {
                        val cfg = call.argument<String>("configJson") ?: ""
                        startEphemeralCoreAsync(cfg, result)
                    }
                    "stopEphemeralCore" -> {
                        stopEphemeralCoreAsync(result)
                    }
                    "getInstalledApps" -> {
                        val includeSystem = call.argument<Boolean>("includeSystemApps") ?: true
                        queryInstalledAppsAsync(includeSystem, result)
                    }
                    "consumeInitialDeepLink" -> {
                        val link = pendingDeepLink
                        pendingDeepLink = null
                        result.success(link)
                    }
                    "exportBackupFile" -> {
                        val suggestedName = call.argument<String>("suggestedName") ?: "axiom_backup.json"
                        val content = call.argument<String>("content") ?: ""
                        pendingExportContent = content
                        pendingExportResult = result
                        val createIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(Intent.EXTRA_TITLE, suggestedName)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(createIntent, EXPORT_BACKUP_REQUEST_CODE)
                    }
                    "importBackupFile" -> {
                        pendingImportResult = result
                        val openIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("application/json", "text/plain", "application/octet-stream")
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(openIntent, IMPORT_BACKUP_REQUEST_CODE)
                    }
                    "pickProfileFile" -> {
                        pendingProfilePickResult = result
                        // Keep type = "*/*" WITHOUT EXTRA_MIME_TYPES so .yaml/.yml files are never grayed out
                        val openIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(openIntent, PICK_PROFILE_REQUEST_CODE)
                    }
                    "getDevicePrimaryAbi" -> {
                        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a"
                        result.success(abi)
                    }
                    "installApk" -> {
                        val filePath = call.argument<String>("filePath") ?: ""
                        val expectedSha256 = call.argument<String>("expectedSha256")
                        installApkAsync(filePath, expectedSha256, result)
                    }
                    "openExternalUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        val opened = runCatching {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            true
                        }.getOrDefault(false)
                        result.success(opened)
                    }
                    "getTailscaleAuthUrl" -> {
                        result.success(AxiomVpnIpc.readTailscaleAuthUrl(applicationContext))
                    }
                    "clearTailscaleState" -> {
                        ioExecutor.execute {
                            val ok = AxiomVpnIpc.clearTailscaleStateDir(applicationContext)
                            mainHandler.post { result.success(ok) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    registerVpnStateReceiver()
                    registerPhysicalNetworkObserver()
                }

                override fun onCancel(arguments: Any?) {
                    unregisterPhysicalNetworkObserver()
                    unregisterVpnStateReceiver()
                    eventSink = null
                }
            })
    }

    /**
     * Strongly-typed TUN-free user-space sing-box CommandServer with real interfaces + LocalResolver
     * so disconnected HTTP 204 URLTest works reliably on Android 11-16 (both Node Mode & Full Profile Mode).
     */
    private fun startEphemeralCoreAsync(configJson: String, result: MethodChannel.Result) {
        ioExecutor.execute {
            var monitorAcquired = false
            try {
                stopEphemeralServerOnly()
                MifanVpnService.ensureLibboxSetupStatic(applicationContext)
                AxiomNetworkMonitor.start(applicationContext)
                monitorAcquired = true

                val ctx = applicationContext
                val platformImpl = object : PlatformInterface {
                    override fun usePlatformAutoDetectInterfaceControl(): Boolean = false
                    override fun autoDetectInterfaceControl(fd: Int) {}
                    override fun openTun(options: TunOptions): Int = error("ephemeral core has no TUN")
                    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
                        AxiomNetworkMonitor.addListener(listener)
                    }
                    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
                        AxiomNetworkMonitor.removeListener(listener)
                    }
                    override fun getInterfaces(): NetworkInterfaceIterator =
                        AxiomPlatformHelper.enumerateInterfaces(ctx)
                    override fun localDNSTransport(): LocalDNSTransport = AxiomLocalResolver
                    override fun underNetworkExtension(): Boolean = false
                    override fun underAppStore(): Boolean = false
                    override fun includeAllNetworks(): Boolean = false
                    override fun clearDNSCache() {}
                    override fun readWIFIState(): WIFIState? = null
                    override fun findConnectionOwner(
                        ipProtocol: Int,
                        sourceAddress: String,
                        sourcePort: Int,
                        destinationAddress: String,
                        destinationPort: Int
                    ): ConnectionOwner = ConnectionOwner().apply { userId = -1 }
                    override fun startNeighborMonitor(listener: NeighborUpdateListener?) {}
                    override fun closeNeighborMonitor(listener: NeighborUpdateListener?) {}
                    override fun sendNotification(notification: LibboxNotification?) {}
                    override fun cancelNotification(identifier: String?, typeID: Int) {}
                    override fun registerMyInterface(name: String?) {}
                    override fun usePlatformBridge(): Boolean = false
                    override fun createBridge(options: BridgeOptions?): BridgeSession = error("unsupported")
                    override fun usePlatformShell(): Boolean = false
                    override fun checkPlatformShell() = error("unsupported")
                    override fun openShellSession(
                        user: PlatformUser?,
                        command: String?,
                        environ: StringIterator?,
                        term: String?,
                        rows: Int,
                        cols: Int
                    ): ShellSession = error("unsupported")
                    override fun lookupUser(username: String?): PlatformUser = error("unsupported")
                    override fun readSystemSSHHostKey(): String = error("unsupported")
                    override fun lookupSFTPServer(): String = ""
                    override fun tailscaleHostname(): String = "axiom-test"
                }

                val handlerImpl = object : CommandServerHandler {
                    override fun serviceStop() {}
                    override fun serviceReload() {}
                    override fun getSystemProxyStatus(): SystemProxyStatus = SystemProxyStatus()
                    override fun setSystemProxyEnabled(isEnabled: Boolean) {}
                    override fun writeDebugMessage(message: String?) {
                        if (!message.isNullOrBlank()) Log.d(TAG, "[test-core] $message")
                    }
                    override fun connectSSHAgent(): Int = -1
                    override fun triggerNativeCrash() {}
                }

                // Do NOT call server.start() here: MifanVpnService owns `<basePath>/command.sock`
                // while VPN is active, and ephemeral URLTest only uses Clash API over loopback HTTP!
                val server = CommandServer(handlerImpl, platformImpl)
                var effectiveJson = configJson
                var skippedCount = 0
                try {
                    server.startOrReloadService(effectiveJson, OverrideOptions())
                } catch (firstErr: Throwable) {
                    Log.w(TAG, "Ephemeral batch config rejected, isolating invalid outbounds: ${firstErr.message}")
                    val filtered = filterValidOutboundsForTest(effectiveJson)
                    if (filtered != null && filtered.validProxyCount > 0) {
                        effectiveJson = filtered.json
                        skippedCount = filtered.skippedCount
                        server.startOrReloadService(effectiveJson, OverrideOptions())
                    } else {
                        throw firstErr
                    }
                }
                ephemeralTestServer = server
                mainHandler.post {
                    result.success(mapOf("ok" to true, "skippedCount" to skippedCount))
                }
            } catch (t: Throwable) {
                Log.e(TAG, "Ephemeral URLTest core failed", t)
                if (monitorAcquired) {
                    AxiomNetworkMonitor.stop()
                }
                mainHandler.post {
                    result.success(
                        mapOf("ok" to false, "message" to (t.message ?: t.toString()))
                    )
                }
            }
        }
    }

    private data class FilteredTestConfig(
        val json: String,
        val validProxyCount: Int,
        val skippedCount: Int
    )

    private fun filterValidOutboundsForTest(configJson: String): FilteredTestConfig? {
        return try {
            val root = JSONObject(configJson)
            val arr = root.optJSONArray("outbounds") ?: return null
            val byTag = LinkedHashMap<String, JSONObject>()
            var directObj: JSONObject? = null
            val proxyList = ArrayList<JSONObject>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val type = obj.optString("type")
                val tag = obj.optString("tag")
                if (type == "direct") {
                    directObj = obj
                } else {
                    proxyList.add(obj)
                }
                if (tag.isNotEmpty()) {
                    byTag[tag] = obj
                }
            }
            if (proxyList.isEmpty()) return null
            val direct = directObj ?: JSONObject().put("type", "direct").put("tag", "direct")

            val validProxies = ArrayList<JSONObject>()
            val validTags = HashSet<String>()
            var skipped = 0

            for (obj in proxyList) {
                val chain = ArrayList<JSONObject>()
                val seen = HashSet<String>()
                var cur: JSONObject? = obj
                var missingDetour = false
                while (cur != null) {
                    val t = cur.optString("tag")
                    if (t.isNotEmpty() && !seen.add(t)) break
                    chain.add(cur)
                    val detour = cur.optString("detour")
                    if (detour.isEmpty() || detour == "direct") break
                    cur = byTag[detour]
                    if (cur == null) {
                        missingDetour = true
                        break
                    }
                }
                if (missingDetour) {
                    skipped++
                    continue
                }
                val probeArr = JSONArray()
                for (c in chain) probeArr.put(c)
                probeArr.put(direct)
                val probeRoot = JSONObject(configJson)
                probeRoot.put("outbounds", probeArr)
                try {
                    Libbox.checkConfig(probeRoot.toString())
                    validProxies.add(obj)
                    val t = obj.optString("tag")
                    if (t.isNotEmpty()) validTags.add(t)
                } catch (e: Throwable) {
                    skipped++
                    Log.w(TAG, "Skipped invalid test outbound [${obj.optString("tag")}/${obj.optString("type")}]: ${e.message}")
                }
            }

            // Second pass: drop any proxy whose detour target was itself dropped
            val finalArr = JSONArray()
            var keptCount = 0
            for (obj in validProxies) {
                val detour = obj.optString("detour")
                if (detour.isNotEmpty() && detour != "direct" && !validTags.contains(detour)) {
                    skipped++
                    continue
                }
                finalArr.put(obj)
                keptCount++
            }
            finalArr.put(direct)
            root.put("outbounds", finalArr)
            FilteredTestConfig(root.toString(), keptCount, skipped)
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to filter ephemeral outbounds: ${t.message}")
            null
        }
    }

    private fun stopEphemeralCoreAsync(result: MethodChannel.Result) {
        ioExecutor.execute {
            stopEphemeralServerOnly()
            mainHandler.post { result.success(null) }
        }
    }

    private fun stopEphemeralServerOnly() {
        val srv = ephemeralTestServer
        ephemeralTestServer = null
        if (srv != null) {
            runCatching { srv.closeService() }
            AxiomNetworkMonitor.stop()
        }
    }

    private fun handleStartVpn(call: MethodCall, result: MethodChannel.Result) {
        val args = mapOf(
            "configJson" to call.argument<String>("configJson"),
            "nodeDisplayName" to (call.argument<String>("nodeDisplayName") ?: "AXIOM"),
            "perAppMode" to (call.argument<String>("perAppMode") ?: "off"),
            "perAppPackages" to (call.argument<List<String>>("perAppPackages") ?: emptyList<String>()),
            "clashApiPort" to (call.argument<Any>("clashApiPort") as? Number)?.toInt(),
            "clashSecret" to call.argument<String>("clashSecret"),
            "mixedPort" to (call.argument<Any>("mixedPort") as? Number)?.toInt(),
            "probePort" to (call.argument<Any>("probePort") as? Number)?.toInt(),
            "groupId" to call.argument<String>("groupId")
        )

        val prepareIntent = VpnService.prepare(this)
        if (prepareIntent != null) {
            pendingStartArgs = args
            pendingStartResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(prepareIntent, VPN_PERMISSION_REQUEST_CODE)
            return
        }

        launchVpnService(args, result)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_PERMISSION_REQUEST_CODE) {
            val args = pendingStartArgs
            val res = pendingStartResult
            pendingStartArgs = null
            pendingStartResult = null

            if (res == null) return
            if (resultCode == Activity.RESULT_OK && args != null) {
                launchVpnService(args, res)
            } else {
                res.success(mapOf("ok" to false, "message" to "VPN permission denied"))
            }
            return
        }
        if (requestCode == EXPORT_BACKUP_REQUEST_CODE) {
            val content = pendingExportContent
            val res = pendingExportResult
            pendingExportContent = null
            pendingExportResult = null
            if (res == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                res.success(false)
                return
            }
            ioExecutor.execute {
                val ok = try {
                    contentResolver.openOutputStream(uri, "wt")?.use { out ->
                        out.write(content.toByteArray(Charsets.UTF_8))
                        out.flush()
                    } != null
                } catch (_: Throwable) {
                    false
                }
                mainHandler.post { res.success(ok) }
            }
            return
        }
        if (requestCode == IMPORT_BACKUP_REQUEST_CODE) {
            val res = pendingImportResult
            pendingImportResult = null
            if (res == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                res.success(null)
                return
            }
            ioExecutor.execute {
                val text = try {
                    contentResolver.openInputStream(uri)?.use { input ->
                        input.readBytes().toString(Charsets.UTF_8).removePrefix("\uFEFF")
                    }
                } catch (_: Throwable) {
                    null
                }
                mainHandler.post { res.success(text) }
            }
            return
        }
        if (requestCode == PICK_PROFILE_REQUEST_CODE) {
            val res = pendingProfilePickResult
            pendingProfilePickResult = null
            if (res == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                res.success(null)
                return
            }
            ioExecutor.execute {
                val payload = try {
                    var displayName = ""
                    contentResolver.query(
                        uri,
                        arrayOf(OpenableColumns.DISPLAY_NAME),
                        null,
                        null,
                        null
                    )?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (idx >= 0) displayName = cursor.getString(idx) ?: ""
                        }
                    }
                    if (displayName.isBlank()) {
                        displayName = uri.lastPathSegment?.substringAfterLast('/') ?: "profile.yaml"
                    }
                    val maxBytes = 25 * 1024 * 1024
                    val text = contentResolver.openInputStream(uri)?.use { input ->
                        val out = ByteArrayOutputStream()
                        val buf = ByteArray(16384)
                        var total = 0
                        while (true) {
                            val n = input.read(buf)
                            if (n <= 0) break
                            total += n
                            if (total > maxBytes) {
                                throw IllegalStateException("Profile exceeds 25 MB limit")
                            }
                            out.write(buf, 0, n)
                        }
                        out.toByteArray().toString(Charsets.UTF_8).removePrefix("\uFEFF")
                    }
                    if (text != null) mapOf("name" to displayName, "content" to text) else null
                } catch (_: Throwable) {
                    null
                }
                mainHandler.post { res.success(payload) }
            }
        }
    }

    private fun launchVpnService(args: Map<String, Any?>, result: MethodChannel.Result) {
        val configJson = args["configJson"] as? String
        if (configJson.isNullOrBlank()) {
            result.success(mapOf("ok" to false, "message" to "Empty configuration"))
            return
        }

        stopEphemeralServerOnly()
        AxiomVpnIpc.stageLaunchConfig(this, configJson)

        @Suppress("UNCHECKED_CAST")
        val packages = ArrayList((args["perAppPackages"] as? List<String>) ?: emptyList())
        val clashPort = (args["clashApiPort"] as? Number)?.toInt() ?: 9090
        val clashSecret = args["clashSecret"] as? String ?: ""
        val mixedPort = (args["mixedPort"] as? Number)?.toInt() ?: 10808
        val probePort = (args["probePort"] as? Number)?.toInt() ?: 0
        val groupId = args["groupId"] as? String ?: ""

        val intent = Intent(this, MifanVpnService::class.java).apply {
            action = MifanVpnService.ACTION_START
            putExtra(
                MifanVpnService.EXTRA_NODE_NAME,
                args["nodeDisplayName"] as? String ?: "AXIOM"
            )
            putExtra(MifanVpnService.EXTRA_PER_APP_MODE, args["perAppMode"] as? String ?: "off")
            putStringArrayListExtra(MifanVpnService.EXTRA_PER_APP_PACKAGES, packages)
            putExtra(MifanVpnService.EXTRA_CLASH_PORT, clashPort)
            putExtra(MifanVpnService.EXTRA_CLASH_SECRET, clashSecret)
            putExtra(MifanVpnService.EXTRA_MIXED_PORT, mixedPort)
            putExtra(MifanVpnService.EXTRA_PROBE_PORT, probePort)
            putExtra(MifanVpnService.EXTRA_GROUP_ID, groupId)
        }

        ContextCompat.startForegroundService(this, intent)
        result.success(
            mapOf(
                "ok" to true,
                "message" to "AXIOM VPN start requested"
            )
        )
    }

    private fun queryInstalledAppsAsync(includeSystem: Boolean, result: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val pm = packageManager
                val apps = pm.getInstalledApplications(0)
                val out = ArrayList<Map<String, Any?>>(apps.size)
                for (info in apps) {
                    if (info.packageName == packageName) continue
                    val isSystem = (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                    if (!includeSystem && isSystem) continue
                    val label = pm.getApplicationLabel(info)?.toString() ?: info.packageName
                    val iconBytes = try {
                        drawableToPngBytes(pm.getApplicationIcon(info))
                    } catch (_: Throwable) {
                        null
                    }
                    out.add(
                        mapOf(
                            "packageName" to info.packageName,
                            "label" to label,
                            "isSystemApp" to isSystem,
                            "iconBytes" to iconBytes
                        )
                    )
                }
                mainHandler.post { result.success(out) }
            } catch (t: Throwable) {
                mainHandler.post {
                    result.error("APP_QUERY_FAILED", t.message, null)
                }
            }
        }
    }

    private fun drawableToPngBytes(drawable: Drawable): ByteArray {
        val size = 64
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            Bitmap.createScaledBitmap(drawable.bitmap, size, size, true)
        } else {
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            bmp
        }
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 80, stream)
        return stream.toByteArray()
    }

    private fun installApkAsync(
        filePath: String,
        expectedSha256: String?,
        result: MethodChannel.Result
    ) {
        ioExecutor.execute {
            try {
                val apkFile = File(filePath)
                if (!apkFile.exists() || !apkFile.isFile || apkFile.length() < 1024 * 1024) {
                    mainHandler.post {
                        result.success(mapOf("ok" to false, "message" to "APK file not found"))
                    }
                    return@execute
                }
                val expected = expectedSha256?.trim()?.lowercase()
                if (!expected.isNullOrBlank()) {
                    val digest = MessageDigest.getInstance("SHA-256")
                    FileInputStream(apkFile).use { input ->
                        val buf = ByteArray(65536)
                        while (true) {
                            val read = input.read(buf)
                            if (read <= 0) break
                            digest.update(buf, 0, read)
                        }
                    }
                    val actual = digest.digest().joinToString("") { "%02x".format(it) }
                    if (actual != expected) {
                        runCatching { apkFile.delete() }
                        mainHandler.post {
                            result.success(mapOf("ok" to false, "message" to "APK checksum verification failed"))
                        }
                        return@execute
                    }
                }
                mainHandler.post {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val settingsIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(settingsIntent)
                            result.success(mapOf("ok" to false, "needsPermission" to true))
                            return@post
                        }
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apkFile
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(mapOf("ok" to true))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "message" to (t.message ?: "Install failed")))
                    }
                }
            } catch (t: Throwable) {
                mainHandler.post {
                    result.success(mapOf("ok" to false, "message" to (t.message ?: "Install failed")))
                }
            }
        }
    }

    override fun onDestroy() {
        unregisterPhysicalNetworkObserver()
        unregisterVpnStateReceiver()
        stopEphemeralServerOnly()
        MifanVpnService.statusListener = null
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
