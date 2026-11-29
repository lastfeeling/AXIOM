package app.mifan.client

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import app.mifan.client.vpn.AxiomLocalResolver
import app.mifan.client.vpn.AxiomNetworkMonitor
import app.mifan.client.vpn.AxiomPlatformHelper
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
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "AxiomMainActivity"
        private const val METHOD_CHANNEL = "app.mifan.client/vpn_control"
        private const val EVENT_CHANNEL = "app.mifan.client/vpn_status"
        private const val VPN_PERMISSION_REQUEST_CODE = 2401
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 2402
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    private var eventSink: EventChannel.EventSink? = null
    private var pendingStartArgs: Map<String, Any?>? = null
    private var pendingStartResult: MethodChannel.Result? = null

    @Volatile
    private var ephemeralTestServer: CommandServer? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureNotificationPermission()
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
                    "getVpnState" -> result.success(MifanVpnService.currentState)
                    "isLibboxAvailable" -> result.success(MifanVpnService.isLibboxAvailable())
                    "updateNotificationTraffic" -> {
                        val speed = call.argument<String>("speedText") ?: ""
                        val total = call.argument<String>("totalText") ?: ""
                        val nodeName = call.argument<String>("nodeDisplayName")
                        if (MifanVpnService.currentState == "connected") {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_TRAFFIC
                                putExtra(MifanVpnService.EXTRA_SPEED_TEXT, speed)
                                putExtra(MifanVpnService.EXTRA_TOTAL_TEXT, total)
                                if (!nodeName.isNullOrBlank()) {
                                    putExtra(MifanVpnService.EXTRA_NODE_NAME, nodeName)
                                }
                            }
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "updateActiveNodeName" -> {
                        val nodeName = call.argument<String>("nodeDisplayName") ?: ""
                        if (MifanVpnService.currentState == "connected" && nodeName.isNotBlank()) {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_NODE
                                putExtra(MifanVpnService.EXTRA_NODE_NAME, nodeName)
                            }
                            startService(intent)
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
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    MifanVpnService.statusListener = { state, message ->
                        mainHandler.post {
                            eventSink?.success(
                                mapOf("state" to state, "message" to (message ?: ""))
                            )
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    MifanVpnService.statusListener = null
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
            try {
                stopEphemeralServerOnly()
                MifanVpnService.ensureLibboxSetupStatic(applicationContext)
                AxiomNetworkMonitor.start(applicationContext)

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

                val server = CommandServer(handlerImpl, platformImpl)
                server.start()
                server.startOrReloadService(configJson, OverrideOptions())
                ephemeralTestServer = server
                mainHandler.post { result.success(mapOf("ok" to true)) }
            } catch (t: Throwable) {
                Log.e(TAG, "Ephemeral URLTest core failed", t)
                mainHandler.post {
                    result.success(
                        mapOf("ok" to false, "message" to (t.message ?: t.toString()))
                    )
                }
            }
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
            runCatching { srv.close() }
            AxiomNetworkMonitor.stop()
        }
    }

    private fun handleStartVpn(call: MethodCall, result: MethodChannel.Result) {
        val args = mapOf(
            "configJson" to call.argument<String>("configJson"),
            "nodeDisplayName" to (call.argument<String>("nodeDisplayName") ?: "AXIOM"),
            "perAppMode" to (call.argument<String>("perAppMode") ?: "off"),
            "perAppPackages" to (call.argument<List<String>>("perAppPackages") ?: emptyList<String>())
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
                res.success(mapOf("ok" to false, "message" to "用户取消了 Android VPN 授权"))
            }
        }
    }

    private fun launchVpnService(args: Map<String, Any?>, result: MethodChannel.Result) {
        val configJson = args["configJson"] as? String
        if (configJson.isNullOrBlank()) {
            result.success(mapOf("ok" to false, "message" to "配置内容为空"))
            return
        }

        stopEphemeralServerOnly()

        @Suppress("UNCHECKED_CAST")
        val packages = ArrayList((args["perAppPackages"] as? List<String>) ?: emptyList())

        val intent = Intent(this, MifanVpnService::class.java).apply {
            action = MifanVpnService.ACTION_START
            putExtra(MifanVpnService.EXTRA_CONFIG_JSON, configJson)
            putExtra(
                MifanVpnService.EXTRA_NODE_NAME,
                args["nodeDisplayName"] as? String ?: "AXIOM"
            )
            putExtra(MifanVpnService.EXTRA_PER_APP_MODE, args["perAppMode"] as? String ?: "off")
            putStringArrayListExtra(MifanVpnService.EXTRA_PER_APP_PACKAGES, packages)
        }

        ContextCompat.startForegroundService(this, intent)
        result.success(
            mapOf(
                "ok" to true,
                "message" to "已提交 AXIOM VPN 启动请求"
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

    override fun onDestroy() {
        stopEphemeralServerOnly()
        MifanVpnService.statusListener = null
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
