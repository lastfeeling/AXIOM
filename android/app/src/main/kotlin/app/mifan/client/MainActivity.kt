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
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import app.mifan.client.vpn.MifanVpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.lang.reflect.Proxy
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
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
    private var ephemeralTestServer: Any? = null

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
     * Spins up a lightweight TUN-free `sing-box` CommandServer in user-space (zero VPN permission)
     * so disconnected HTTP 204 URLTest works on Android for both Node Mode and Full Profile Mode!
     */
    private fun startEphemeralCoreAsync(configJson: String, result: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                stopEphemeralServerOnly()
                if (!MifanVpnService.isLibboxAvailable()) {
                    mainHandler.post {
                        result.success(mapOf("ok" to false, "message" to "libbox.aar 未内置"))
                    }
                    return@execute
                }
                MifanVpnService.ensureLibboxSetupStatic(applicationContext)

                val libboxClass = Class.forName("io.nekohasekai.libbox.Libbox")
                val platformInterfaceClass =
                    Class.forName("io.nekohasekai.libbox.PlatformInterface")
                val commandHandlerClass =
                    Class.forName("io.nekohasekai.libbox.CommandServerHandler")
                val overrideOptsClass =
                    Class.forName("io.nekohasekai.libbox.OverrideOptions")

                // TUN-free PlatformInterface: uses standard Android INTERNET sockets directly
                val platformProxy = Proxy.newProxyInstance(
                    platformInterfaceClass.classLoader,
                    arrayOf(platformInterfaceClass)
                ) { _, method, _ ->
                    when (method.name) {
                        "usePlatformAutoDetectInterfaceControl" -> false
                        "underNetworkExtension" -> false
                        "includeAllNetworks" -> false
                        "usePlatformBridge" -> false
                        "usePlatformShell" -> false
                        "getInterfaces" -> {
                            val iface =
                                Class.forName("io.nekohasekai.libbox.NetworkInterfaceIterator")
                            Proxy.newProxyInstance(iface.classLoader, arrayOf(iface)) { _, m, _ ->
                                when (m.name) {
                                    "hasNext" -> false
                                    "len" -> 0
                                    else -> null
                                }
                            }
                        }
                        "tailscaleHostname" -> "axiom-test"
                        else -> when (method.returnType) {
                            Boolean::class.javaPrimitiveType -> false
                            Int::class.javaPrimitiveType -> 0
                            Long::class.javaPrimitiveType -> 0L
                            String::class.java -> ""
                            else -> null
                        }
                    }
                }

                val handlerProxy = Proxy.newProxyInstance(
                    commandHandlerClass.classLoader,
                    arrayOf(commandHandlerClass)
                ) { _, method, _ ->
                    when (method.name) {
                        "connectSSHAgent" -> -1
                        "getSystemProxyStatus" -> {
                            try {
                                Class.forName("io.nekohasekai.libbox.SystemProxyStatus")
                                    .getDeclaredConstructor().newInstance()
                            } catch (_: Throwable) {
                                null
                            }
                        }
                        else -> null
                    }
                }

                val server = libboxClass.getMethod(
                    "newCommandServer",
                    commandHandlerClass,
                    platformInterfaceClass
                ).invoke(null, handlerProxy, platformProxy)

                server.javaClass.getMethod("start").invoke(server)
                val overrideOpts = overrideOptsClass.getDeclaredConstructor().newInstance()
                server.javaClass.getMethod(
                    "startOrReloadService",
                    String::class.java,
                    overrideOptsClass
                ).invoke(server, configJson, overrideOpts)

                ephemeralTestServer = server
                mainHandler.post { result.success(mapOf("ok" to true)) }
            } catch (t: Throwable) {
                val root = t.cause ?: t
                mainHandler.post {
                    result.success(
                        mapOf("ok" to false, "message" to (root.message ?: root.toString()))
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
            try {
                srv.javaClass.getMethod("closeService").invoke(srv)
            } catch (_: Throwable) {
            }
            try {
                srv.javaClass.getMethod("close").invoke(srv)
            } catch (_: Throwable) {
            }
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
