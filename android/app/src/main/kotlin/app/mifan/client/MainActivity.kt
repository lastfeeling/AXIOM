package app.mifan.client

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import app.mifan.client.vpn.MifanVpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "app.mifan.client/vpn_control"
        private const val EVENT_CHANNEL = "app.mifan.client/vpn_status"
        private const val VPN_PERMISSION_REQUEST_CODE = 2401
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    private var eventSink: EventChannel.EventSink? = null
    private var pendingStartArgs: Map<String, Any?>? = null
    private var pendingStartResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> handleStartVpn(call, result)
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
                        if (MifanVpnService.currentState == "connected") {
                            val intent = Intent(this, MifanVpnService::class.java).apply {
                                action = MifanVpnService.ACTION_UPDATE_TRAFFIC
                                putExtra(MifanVpnService.EXTRA_SPEED_TEXT, speed)
                                putExtra(MifanVpnService.EXTRA_TOTAL_TEXT, total)
                            }
                            startService(intent)
                        }
                        result.success(null)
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

    private fun handleStartVpn(call: MethodCall, result: MethodChannel.Result) {
        val args = mapOf(
            "configJson" to call.argument<String>("configJson"),
            "nodeDisplayName" to (call.argument<String>("nodeDisplayName") ?: "Mifan"),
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

        @Suppress("UNCHECKED_CAST")
        val packages = ArrayList((args["perAppPackages"] as? List<String>) ?: emptyList())

        val intent = Intent(this, MifanVpnService::class.java).apply {
            action = MifanVpnService.ACTION_START
            putExtra(MifanVpnService.EXTRA_CONFIG_JSON, configJson)
            putExtra(MifanVpnService.EXTRA_NODE_NAME, args["nodeDisplayName"] as? String ?: "Mifan")
            putExtra(MifanVpnService.EXTRA_PER_APP_MODE, args["perAppMode"] as? String ?: "off")
            putStringArrayListExtra(MifanVpnService.EXTRA_PER_APP_PACKAGES, packages)
        }

        ContextCompat.startForegroundService(this, intent)
        result.success(
            mapOf(
                "ok" to true,
                "message" to "已提交 MifanVpnService 启动请求"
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
        MifanVpnService.statusListener = null
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
