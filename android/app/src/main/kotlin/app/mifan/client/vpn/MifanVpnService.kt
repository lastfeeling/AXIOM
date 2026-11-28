package app.mifan.client.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import app.mifan.client.MainActivity
import java.io.File
import java.lang.reflect.Proxy
import java.net.InetSocketAddress
import java.util.concurrent.Executors

/**
 * Independent foreground Android VpnService bridging Mifan Flutter UI to sing-box v1.14.6 `libbox.aar`.
 * Verified against `io.nekohasekai.libbox` v1.14.6 CommandServer + PlatformInterface APIs:
 * - Libbox.setup(SetupOptions)
 * - CommandServer = Libbox.newCommandServer(CommandServerHandler, PlatformInterface)
 * - commandServer.start() -> commandServer.startOrReloadService(configJson, OverrideOptions())
 * - PlatformInterface: openTun, autoDetectInterfaceControl, findConnectionOwner, interface monitor
 */
class MifanVpnService : VpnService() {

    companion object {
        private const val TAG = "MifanVpnService"
        private const val CHANNEL_ID = "mifan_vpn_channel"
        private const val NOTIFICATION_ID = 1001

        const val ACTION_START = "app.mifan.client.vpn.ACTION_START"
        const val ACTION_STOP = "app.mifan.client.vpn.ACTION_STOP"
        const val ACTION_UPDATE_TRAFFIC = "app.mifan.client.vpn.ACTION_UPDATE_TRAFFIC"

        const val EXTRA_CONFIG_JSON = "configJson"
        const val EXTRA_NODE_NAME = "nodeDisplayName"
        const val EXTRA_PER_APP_MODE = "perAppMode"
        const val EXTRA_PER_APP_PACKAGES = "perAppPackages"
        const val EXTRA_SPEED_TEXT = "speedText"
        const val EXTRA_TOTAL_TEXT = "totalText"

        @Volatile
        var currentState: String = "disconnected"
            private set

        @Volatile
        var statusListener: ((state: String, message: String?) -> Unit)? = null

        @Volatile
        private var libboxInitialized = false

        fun isLibboxAvailable(): Boolean {
            return try {
                Class.forName("io.nekohasekai.libbox.Libbox")
                true
            } catch (_: Throwable) {
                false
            }
        }
    }

    private val worker = Executors.newSingleThreadExecutor()
    private var tunPfd: ParcelFileDescriptor? = null
    private var commandServer: Any? = null
    private var activeNodeName: String = "Mifan"
    private var perAppMode: String = "off"
    private var perAppPackages: List<String> = emptyList()
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                worker.execute {
                    stopTunnel(notify = true)
                }
                return START_NOT_STICKY
            }

            ACTION_UPDATE_TRAFFIC -> {
                val speed = intent.getStringExtra(EXTRA_SPEED_TEXT) ?: ""
                val total = intent.getStringExtra(EXTRA_TOTAL_TEXT) ?: ""
                if (currentState == "connected") {
                    updateNotification(
                        title = "Mifan · $activeNodeName",
                        content = if (total.isNotEmpty()) "$speed  ($total)" else speed
                    )
                }
                return START_STICKY
            }

            ACTION_START, null -> {
                val configJson = intent?.getStringExtra(EXTRA_CONFIG_JSON)
                activeNodeName = intent?.getStringExtra(EXTRA_NODE_NAME) ?: "Mifan"
                perAppMode = intent?.getStringExtra(EXTRA_PER_APP_MODE) ?: "off"
                perAppPackages =
                    intent?.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList()

                if (configJson.isNullOrBlank()) {
                    emitState("error", "未收到有效的 sing-box 配置内容")
                    stopSelf()
                    return START_NOT_STICKY
                }

                startForegroundCompat(
                    buildNotification(
                        title = "Mifan · 正在连接 $activeNodeName",
                        content = "正在初始化 sing-box 内核..."
                    )
                )
                worker.execute {
                    startTunnelInternal(configJson)
                }
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() {
        worker.execute { stopTunnel(notify = true) }
        super.onRevoke()
    }

    override fun onDestroy() {
        stopCoreObjectsOnly()
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun startTunnelInternal(configJson: String) {
        stopCoreObjectsOnly()
        emitState("connecting", "正在启动 sing-box VPN 隧道...")

        if (!isLibboxAvailable()) {
            emitState(
                "error",
                "当前 APK 尚未内置 android/app/libs/libbox.aar（请从 GitHub Actions build-libbox.yml 下载放入后重新构建）"
            )
            stopSelf()
            return
        }

        try {
            val libboxClass = Class.forName("io.nekohasekai.libbox.Libbox")
            ensureLibboxSetup(libboxClass)

            val version = try {
                libboxClass.getMethod("version").invoke(null)?.toString() ?: "unknown"
            } catch (_: Throwable) {
                "unknown"
            }
            Log.i(TAG, "Starting libbox v$version")

            val platformInterfaceClass =
                Class.forName("io.nekohasekai.libbox.PlatformInterface")
            val commandHandlerClass =
                Class.forName("io.nekohasekai.libbox.CommandServerHandler")
            val overrideOptsClass =
                Class.forName("io.nekohasekai.libbox.OverrideOptions")

            val platformProxy = createPlatformInterfaceProxy(platformInterfaceClass)
            val handlerProxy = createCommandServerHandlerProxy(commandHandlerClass)

            val newServerMethod = libboxClass.getMethod(
                "newCommandServer",
                commandHandlerClass,
                platformInterfaceClass
            )
            val server = newServerMethod.invoke(null, handlerProxy, platformProxy)
                ?: throw IllegalStateException("Libbox.newCommandServer 返回 null")

            server.javaClass.getMethod("start").invoke(server)

            val overrideOpts = overrideOptsClass.getDeclaredConstructor().newInstance()
            server.javaClass.getMethod(
                "startOrReloadService",
                String::class.java,
                overrideOptsClass
            ).invoke(server, configJson, overrideOpts)

            commandServer = server
            emitState("connected", "sing-box v$version VPN 隧道已建立 ($activeNodeName)")
            updateNotification(
                title = "Mifan · $activeNodeName",
                content = "sing-box v$version 运行中 · 等待流量..."
            )
        } catch (t: Throwable) {
            val root = unwrapInvocationException(t)
            Log.e(TAG, "Failed to start libbox service", root)
            stopCoreObjectsOnly()
            emitState("error", "内核启动失败: ${root.message ?: root.javaClass.simpleName}")
            stopSelf()
        }
    }

    private fun unwrapInvocationException(t: Throwable): Throwable {
        var cur: Throwable = t
        while (cur.cause != null && (cur is java.lang.reflect.InvocationTargetException || cur.message == null)) {
            cur = cur.cause!!
        }
        return cur
    }

    private fun ensureLibboxSetup(libboxClass: Class<*>) {
        if (libboxInitialized) return
        val baseDir = File(filesDir, "singbox").apply { mkdirs() }
        val workingDir = File(baseDir, "working").apply { mkdirs() }
        val tempDir = File(cacheDir, "singbox_tmp").apply { mkdirs() }

        val setupOptsClass = Class.forName("io.nekohasekai.libbox.SetupOptions")
        val opts = setupOptsClass.getDeclaredConstructor().newInstance()
        setupOptsClass.getMethod("setBasePath", String::class.java)
            .invoke(opts, baseDir.absolutePath)
        setupOptsClass.getMethod("setWorkingPath", String::class.java)
            .invoke(opts, workingDir.absolutePath)
        setupOptsClass.getMethod("setTempPath", String::class.java)
            .invoke(opts, tempDir.absolutePath)
        setupOptsClass.getMethod("setFixAndroidStack", Boolean::class.javaPrimitiveType)
            .invoke(opts, true)
        setupOptsClass.getMethod("setLogMaxLines", Long::class.javaPrimitiveType)
            .invoke(opts, 300L)

        libboxClass.getMethod("setup", setupOptsClass).invoke(null, opts)
        libboxInitialized = true
    }

    private fun createCommandServerHandlerProxy(handlerClass: Class<*>): Any {
        return Proxy.newProxyInstance(
            handlerClass.classLoader,
            arrayOf(handlerClass)
        ) { _, method, args ->
            when (method.name) {
                "serviceStop" -> {
                    worker.execute { stopTunnel(notify = true) }
                    null
                }
                "serviceReload" -> null
                "getSystemProxyStatus" -> {
                    try {
                        Class.forName("io.nekohasekai.libbox.SystemProxyStatus")
                            .getDeclaredConstructor().newInstance()
                    } catch (_: Throwable) {
                        null
                    }
                }
                "setSystemProxyEnabled" -> null
                "writeDebugMessage" -> {
                    val msg = args?.firstOrNull()?.toString()
                    if (!msg.isNullOrBlank()) Log.d(TAG, "[libbox] $msg")
                    null
                }
                "connectSSHAgent" -> -1
                else -> defaultReturnValue(method.returnType)
            }
        }
    }

    private fun createPlatformInterfaceProxy(platformInterfaceClass: Class<*>): Any {
        return Proxy.newProxyInstance(
            platformInterfaceClass.classLoader,
            arrayOf(platformInterfaceClass)
        ) { _, method, args ->
            when (method.name) {
                "openTun" -> openTunFromLibboxOptions(args?.firstOrNull())
                "autoDetectInterfaceControl" -> {
                    val fd = (args?.firstOrNull() as? Number)?.toInt() ?: -1
                    if (fd >= 0) protect(fd)
                    null
                }
                "usePlatformAutoDetectInterfaceControl" -> true
                "underNetworkExtension" -> false
                "includeAllNetworks" -> false
                "usePlatformBridge" -> false
                "usePlatformShell" -> false
                "clearDNSCache" -> null
                "startDefaultInterfaceMonitor" -> {
                    startDefaultInterfaceMonitor(args?.firstOrNull())
                    null
                }
                "closeDefaultInterfaceMonitor" -> {
                    closeDefaultInterfaceMonitor()
                    null
                }
                "startNeighborMonitor", "closeNeighborMonitor" -> null
                "findConnectionOwner" -> findConnectionOwnerObj(args)
                "getInterfaces" -> createEmptyIterator("io.nekohasekai.libbox.NetworkInterfaceIterator")
                "readWIFIState" -> null
                "localDNSTransport" -> null
                "sendNotification", "cancelNotification", "registerMyInterface" -> null
                "tailscaleHostname" -> "mifan-android"
                else -> defaultReturnValue(method.returnType)
            }
        }
    }

    private fun openTunFromLibboxOptions(options: Any?): Int {
        val builder = Builder()
            .setSession("Mifan")
            .setMtu(readIntOption(options, "getMTU", 9000))

        // Read IPv4 & IPv6 addresses from libbox TunOptions
        var addedAddress = false
        try {
            val inet4Iter = options?.javaClass?.getMethod("getInet4Address")?.invoke(options)
            addedAddress = applyPrefixIterator(inet4Iter) { addr, prefix ->
                builder.addAddress(addr, prefix)
            } || addedAddress

            val inet6Iter = options?.javaClass?.getMethod("getInet6Address")?.invoke(options)
            applyPrefixIterator(inet6Iter) { addr, prefix ->
                builder.addAddress(addr, prefix)
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Reading TunOptions addresses failed, using default: ${e.message}")
        }
        if (!addedAddress) {
            builder.addAddress("172.19.0.1", 30)
        }

        // Read routes
        var addedRoute = false
        try {
            val route4Iter = options?.javaClass?.getMethod("getInet4RouteAddress")?.invoke(options)
            addedRoute = applyPrefixIterator(route4Iter) { addr, prefix ->
                builder.addRoute(addr, prefix)
            } || addedRoute

            val route6Iter = options?.javaClass?.getMethod("getInet6RouteAddress")?.invoke(options)
            applyPrefixIterator(route6Iter) { addr, prefix ->
                builder.addRoute(addr, prefix)
            }
        } catch (_: Throwable) {
        }
        if (!addedRoute) {
            builder.addRoute("0.0.0.0", 0)
        }

        // Read DNS servers (v1.14+ returns StringIterator)
        var addedDns = false
        try {
            val dnsIter = options?.javaClass?.getMethod("getDNSServerAddress")?.invoke(options)
            if (dnsIter != null) {
                val hasNext = dnsIter.javaClass.getMethod("hasNext")
                val next = dnsIter.javaClass.getMethod("next")
                while (hasNext.invoke(dnsIter) == true) {
                    val dnsAddr = next.invoke(dnsIter)?.toString()
                    if (!dnsAddr.isNullOrBlank()) {
                        builder.addDnsServer(dnsAddr)
                        addedDns = true
                    }
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Reading TunOptions DNS failed, using default: ${e.message}")
        }
        if (!addedDns) {
            builder.addDnsServer("172.19.0.2")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        // Per-App Proxy enforcement (always keep self excluded to prevent routing loops)
        when (perAppMode) {
            "allowSelected" -> {
                if (perAppPackages.isNotEmpty()) {
                    for (pkg in perAppPackages) {
                        if (pkg == packageName) continue
                        try {
                            builder.addAllowedApplication(pkg)
                        } catch (_: PackageManager.NameNotFoundException) {
                        }
                    }
                } else {
                    builder.addDisallowedApplication(packageName)
                }
            }
            "bypassSelected" -> {
                builder.addDisallowedApplication(packageName)
                for (pkg in perAppPackages) {
                    if (pkg == packageName) continue
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (_: PackageManager.NameNotFoundException) {
                    }
                }
            }
            else -> {
                builder.addDisallowedApplication(packageName)
            }
        }

        val pfd = builder.establish()
            ?: throw IllegalStateException("Android VpnService.Builder.establish() 返回 null（未授予 VPN 权限）")
        tunPfd = pfd
        return pfd.fd
    }

    private fun applyPrefixIterator(
        iter: Any?,
        consumer: (address: String, prefix: Int) -> Unit
    ): Boolean {
        if (iter == null) return false
        val hasNext = iter.javaClass.getMethod("hasNext")
        val next = iter.javaClass.getMethod("next")
        var count = 0
        while (hasNext.invoke(iter) == true) {
            val prefixObj = next.invoke(iter) ?: continue
            val addr = prefixObj.javaClass.getMethod("address").invoke(prefixObj)?.toString()
            val prefixLen = (prefixObj.javaClass.getMethod("prefix").invoke(prefixObj) as? Number)?.toInt()
            if (!addr.isNullOrBlank() && prefixLen != null) {
                consumer(addr, prefixLen)
                count++
            }
        }
        return count > 0
    }

    private fun readIntOption(obj: Any?, methodName: String, fallback: Int): Int {
        return try {
            val v = obj?.javaClass?.getMethod(methodName)?.invoke(obj)
            (v as? Number)?.toInt()?.takeIf { it > 0 } ?: fallback
        } catch (_: Throwable) {
            fallback
        }
    }

    private fun createEmptyIterator(interfaceClassName: String): Any? {
        return try {
            val iface = Class.forName(interfaceClassName)
            Proxy.newProxyInstance(iface.classLoader, arrayOf(iface)) { _, m, _ ->
                when (m.name) {
                    "hasNext" -> false
                    "len" -> 0
                    else -> null
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun createStringIterator(items: List<String>): Any {
        val iface = Class.forName("io.nekohasekai.libbox.StringIterator")
        var index = 0
        return Proxy.newProxyInstance(iface.classLoader, arrayOf(iface)) { _, m, _ ->
            when (m.name) {
                "hasNext" -> index < items.size
                "len" -> items.size
                "next" -> if (index < items.size) items[index++] else ""
                else -> null
            }
        }
    }

    private fun startDefaultInterfaceMonitor(listener: Any?) {
        closeDefaultInterfaceMonitor()
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val updateMethod = listener?.javaClass?.methods
            ?.firstOrNull { it.name == "updateDefaultInterface" } ?: return

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                notifyInterface(cm, network, listener, updateMethod)
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                notifyInterface(cm, network, listener, updateMethod)
            }

            override fun onLost(network: Network) {
                try {
                    invokeUpdateDefault(listener, updateMethod, "", -1, false, false)
                } catch (_: Throwable) {
                }
            }
        }
        networkCallback = callback
        val req = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        try {
            cm.registerNetworkCallback(req, callback)
        } catch (e: Throwable) {
            Log.w(TAG, "registerNetworkCallback warning: ${e.message}")
        }
    }

    private fun notifyInterface(
        cm: ConnectivityManager,
        network: Network,
        listener: Any,
        updateMethod: java.lang.reflect.Method
    ) {
        val lp = cm.getLinkProperties(network) ?: return
        val caps = cm.getNetworkCapabilities(network)
        val ifaceName = lp.interfaceName ?: return
        val ifaceIdx = try {
            java.net.NetworkInterface.getByName(ifaceName)?.index ?: 0
        } catch (_: Throwable) {
            0
        }
        val isExpensive = caps != null && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        try {
            invokeUpdateDefault(listener, updateMethod, ifaceName, ifaceIdx, isExpensive, false)
        } catch (_: Throwable) {
        }
    }

    private fun invokeUpdateDefault(
        listener: Any,
        method: java.lang.reflect.Method,
        name: String,
        index: Int,
        isExpensive: Boolean,
        isConstrained: Boolean
    ) {
        when (method.parameterTypes.size) {
            4 -> method.invoke(listener, name, index, isExpensive, isConstrained)
            2 -> method.invoke(listener, name, index)
        }
    }

    private fun closeDefaultInterfaceMonitor() {
        val cb = networkCallback ?: return
        networkCallback = null
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(cb)
        } catch (_: Throwable) {
        }
    }

    private fun findConnectionOwnerObj(args: Array<out Any?>?): Any {
        val ownerClass = Class.forName("io.nekohasekai.libbox.ConnectionOwner")
        val owner = ownerClass.getDeclaredConstructor().newInstance()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || args == null || args.size < 5) {
            ownerClass.getMethod("setUserId", Int::class.javaPrimitiveType).invoke(owner, -1)
            return owner
        }
        try {
            val protocol = (args[0] as Number).toInt()
            val srcAddr = args[1]?.toString() ?: ""
            val srcPort = (args[2] as Number).toInt()
            val dstAddr = args[3]?.toString() ?: ""
            val dstPort = (args[4] as Number).toInt()
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val uid = cm.getConnectionOwnerUid(
                protocol,
                InetSocketAddress(srcAddr, srcPort),
                InetSocketAddress(dstAddr, dstPort)
            )
            ownerClass.getMethod("setUserId", Int::class.javaPrimitiveType).invoke(owner, uid)
            if (uid >= 0) {
                val pkgs = packageManager.getPackagesForUid(uid)?.toList() ?: emptyList()
                if (pkgs.isNotEmpty()) {
                    val strIterClass = Class.forName("io.nekohasekai.libbox.StringIterator")
                    ownerClass.getMethod("setAndroidPackageNames", strIterClass)
                        .invoke(owner, createStringIterator(pkgs))
                    ownerClass.getMethod("setProcessPath", String::class.java)
                        .invoke(owner, pkgs.first())
                }
            }
        } catch (_: Throwable) {
            ownerClass.getMethod("setUserId", Int::class.javaPrimitiveType).invoke(owner, -1)
        }
        return owner
    }

    private fun defaultReturnValue(type: Class<*>): Any? = when (type) {
        Boolean::class.javaPrimitiveType -> false
        Int::class.javaPrimitiveType -> 0
        Long::class.javaPrimitiveType -> 0L
        Double::class.javaPrimitiveType -> 0.0
        Float::class.javaPrimitiveType -> 0f
        String::class.java -> ""
        else -> null
    }

    private fun stopCoreObjectsOnly() {
        closeDefaultInterfaceMonitor()
        val srv = commandServer
        commandServer = null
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
        try {
            tunPfd?.close()
        } catch (_: Throwable) {
        }
        tunPfd = null
    }

    private fun stopTunnel(notify: Boolean) {
        stopCoreObjectsOnly()
        if (notify) {
            emitState("disconnected", "VPN 隧道已断开")
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun emitState(state: String, message: String?) {
        currentState = state
        statusListener?.invoke(state, message)
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Mifan 代理服务",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "显示代理连接状态与实时上下行网速"
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(title: String, content: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, MifanVpnService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentTitle(title)
            .setContentText(content)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPending)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "断开", stopPending)
            .build()
    }

    private fun updateNotification(title: String, content: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIFICATION_ID, buildNotification(title, content))
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }
}
