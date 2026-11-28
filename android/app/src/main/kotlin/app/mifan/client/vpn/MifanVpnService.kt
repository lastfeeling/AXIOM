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
import android.net.TrafficStats
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.Process
import android.util.Log
import androidx.core.app.NotificationCompat
import app.mifan.client.MainActivity
import app.mifan.client.R
import app.mifan.client.vpn.AxiomPlatformHelper.toIpPrefixCompat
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
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Strongly-typed foreground Android VpnService implementing official sing-box v1.14.6
 * `PlatformInterface` + `CommandServerHandler` + `DefaultNetworkMonitor` + `LocalResolver`.
 */
class MifanVpnService : VpnService(), PlatformInterface, CommandServerHandler {

    companion object {
        private const val TAG = "AxiomVpnService"
        private const val CHANNEL_ID = "axiom_vpn_status_v2"
        private const val NOTIFICATION_ID = 1001

        const val ACTION_START = "app.mifan.client.vpn.ACTION_START"
        const val ACTION_STOP = "app.mifan.client.vpn.ACTION_STOP"
        const val ACTION_UPDATE_TRAFFIC = "app.mifan.client.vpn.ACTION_UPDATE_TRAFFIC"
        const val ACTION_UPDATE_NODE = "app.mifan.client.vpn.ACTION_UPDATE_NODE"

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
                Libbox.version()
                true
            } catch (_: Throwable) {
                false
            }
        }

        @Synchronized
        fun ensureLibboxSetupStatic(context: Context) {
            if (libboxInitialized) return
            val baseDir = File(context.filesDir, "singbox").apply { mkdirs() }
            val workingDir = File(baseDir, "working").apply { mkdirs() }
            val tempDir = File(context.cacheDir, "singbox_tmp").apply { mkdirs() }

            val opts = SetupOptions().apply {
                basePath = baseDir.absolutePath
                workingPath = workingDir.absolutePath
                tempPath = tempDir.absolutePath
                fixAndroidStack = true
                logMaxLines = 300L
            }
            Libbox.setup(opts)
            libboxInitialized = true
        }
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val tickerExecutor: ScheduledExecutorService =
        Executors.newSingleThreadScheduledExecutor()
    private var tickerFuture: ScheduledFuture<*>? = null

    private var tunPfd: ParcelFileDescriptor? = null
    private var commandServer: CommandServer? = null

    @Volatile
    private var activeNodeName: String = "AXIOM"
    private var perAppMode: String = "off"
    private var perAppPackages: List<String> = emptyList()

    private var baseTxBytes: Long = 0L
    private var baseRxBytes: Long = 0L
    private var lastTxBytes: Long = 0L
    private var lastRxBytes: Long = 0L
    private var lastClashUpdateMs: Long = 0L

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                worker.execute { stopTunnel(notify = true) }
                return START_NOT_STICKY
            }

            ACTION_UPDATE_NODE -> {
                val newName = intent.getStringExtra(EXTRA_NODE_NAME)
                if (!newName.isNullOrBlank()) {
                    activeNodeName = newName
                    if (currentState == "connected") {
                        updateNotification(
                            title = "AXIOM · $activeNodeName",
                            content = "已切换节点 · 正在统计速率..."
                        )
                    }
                }
                return START_STICKY
            }

            ACTION_UPDATE_TRAFFIC -> {
                val speed = intent.getStringExtra(EXTRA_SPEED_TEXT) ?: ""
                val total = intent.getStringExtra(EXTRA_TOTAL_TEXT) ?: ""
                val newNode = intent.getStringExtra(EXTRA_NODE_NAME)
                if (!newNode.isNullOrBlank()) {
                    activeNodeName = newNode
                }
                if (currentState == "connected" && speed.isNotEmpty()) {
                    lastClashUpdateMs = System.currentTimeMillis()
                    updateNotification(
                        title = "AXIOM · $activeNodeName",
                        content = if (total.isNotEmpty()) "$speed  ·  $total" else speed
                    )
                }
                return START_STICKY
            }

            ACTION_START, null -> {
                val configJson = intent?.getStringExtra(EXTRA_CONFIG_JSON)
                activeNodeName = intent?.getStringExtra(EXTRA_NODE_NAME) ?: "AXIOM"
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
                        title = "AXIOM · $activeNodeName",
                        content = "正在建立加密隧道..."
                    )
                )
                worker.execute { startTunnelInternal(configJson) }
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
        stopNativeTrafficTicker()
        stopCoreObjectsOnly()
        tickerExecutor.shutdownNow()
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun startTunnelInternal(configJson: String) {
        stopNativeTrafficTicker()
        stopCoreObjectsOnly()
        emitState("connecting", "正在启动 sing-box VPN 隧道...")

        try {
            ensureLibboxSetupStatic(applicationContext)
            // Start monitoring physical non-VPN network BEFORE sing-box binds sockets or resolves DNS!
            AxiomNetworkMonitor.start(applicationContext)

            val version = runCatching { Libbox.version() }.getOrDefault("1.14")
            val server = CommandServer(this, this)
            server.start()
            server.startOrReloadService(configJson, OverrideOptions())

            commandServer = server
            emitState("connected", "AXIOM 隧道已连接 ($activeNodeName · sing-box $version)")
            updateNotification(
                title = "AXIOM · $activeNodeName",
                content = "↑ 0 B/s   ↓ 0 B/s"
            )
            startNativeTrafficTicker()
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to start libbox service", t)
            stopCoreObjectsOnly()
            emitState("error", "内核启动失败: ${t.message ?: t.javaClass.simpleName}")
            stopSelf()
        }
    }

    // ==================== Official PlatformInterface Implementation ====================

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        if (fd >= 0) {
            protect(fd)
        }
    }

    override fun openTun(options: TunOptions): Int {
        if (prepare(this) != null) {
            error("android: missing VPN permission")
        }

        val mtu = options.mtu.takeIf { it in 1280..1500 } ?: 1400
        val builder = Builder()
            .setSession("AXIOM")
            .setMtu(mtu)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        // 1. TUN Addresses (IPv4 + IPv6)
        var hasV4Addr = false
        val inet4Addr = options.inet4Address
        while (inet4Addr.hasNext()) {
            val p = inet4Addr.next()
            builder.addAddress(p.address(), p.prefix())
            hasV4Addr = true
        }
        if (!hasV4Addr) {
            builder.addAddress("172.19.0.1", 30)
            hasV4Addr = true
        }

        var hasV6Addr = false
        val inet6Addr = options.inet6Address
        while (inet6Addr.hasNext()) {
            val p = inet6Addr.next()
            builder.addAddress(p.address(), p.prefix())
            hasV6Addr = true
        }
        if (!hasV6Addr) {
            builder.addAddress("fdfe:dcba:9876::1", 126)
            hasV6Addr = true
        }

        // 2. DNS Servers inside TUN
        var addedDns = false
        val dnsMode = runCatching { options.dnsMode?.value ?: "" }.getOrDefault("")
        if (dnsMode != Libbox.DNSModeDisabled) {
            runCatching {
                val dnsIter = options.dnsServerAddress
                while (dnsIter.hasNext()) {
                    val addr = dnsIter.next()
                    if (addr.isNotBlank()) {
                        builder.addDnsServer(addr)
                        addedDns = true
                    }
                }
            }
        }
        if (!addedDns) {
            builder.addDnsServer("172.19.0.2")
        }

        // 3. Routes (official Android 13+ addRoute + excludeRoute, legacy routeRange)
        if (options.autoRoute) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val r4 = options.inet4RouteAddress
                if (r4.hasNext()) {
                    while (r4.hasNext()) {
                        builder.addRoute(r4.next().toIpPrefixCompat())
                    }
                } else if (hasV4Addr) {
                    builder.addRoute("0.0.0.0", 0)
                }

                val r6 = options.inet6RouteAddress
                if (r6.hasNext()) {
                    while (r6.hasNext()) {
                        builder.addRoute(r6.next().toIpPrefixCompat())
                    }
                } else if (hasV6Addr) {
                    builder.addRoute("::", 0)
                }

                val ex4 = options.inet4RouteExcludeAddress
                while (ex4.hasNext()) {
                    runCatching { builder.excludeRoute(ex4.next().toIpPrefixCompat()) }
                }

                val ex6 = options.inet6RouteExcludeAddress
                while (ex6.hasNext()) {
                    runCatching { builder.excludeRoute(ex6.next().toIpPrefixCompat()) }
                }
            } else {
                var addedV4 = false
                val r4 = options.inet4RouteRange
                while (r4.hasNext()) {
                    val p = r4.next()
                    builder.addRoute(p.address(), p.prefix())
                    addedV4 = true
                }
                if (!addedV4 && hasV4Addr) {
                    builder.addRoute("0.0.0.0", 0)
                }

                var addedV6 = false
                val r6 = options.inet6RouteRange
                while (r6.hasNext()) {
                    val p = r6.next()
                    builder.addRoute(p.address(), p.prefix())
                    addedV6 = true
                }
                if (!addedV6 && hasV6Addr) {
                    builder.addRoute("::", 0)
                }
            }
        }

        // 4. Per-App Proxy (always exclude AXIOM itself to avoid TUN routing loops)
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
            ?: error("Android VpnService.Builder.establish() 返回 null")
        tunPfd = pfd
        Log.i(TAG, "TUN established fd=${pfd.fd}, mtu=$mtu")
        return pfd.fd
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        AxiomNetworkMonitor.start(applicationContext)
        AxiomNetworkMonitor.setListener(listener)
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        AxiomNetworkMonitor.setListener(null)
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        return AxiomPlatformHelper.enumerateInterfaces(applicationContext)
    }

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
    ): ConnectionOwner {
        val owner = ConnectionOwner()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            owner.userId = -1
            return owner
        }
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val uid = cm.getConnectionOwnerUid(
                ipProtocol,
                InetSocketAddress(sourceAddress, sourcePort),
                InetSocketAddress(destinationAddress, destinationPort)
            )
            owner.userId = uid
            if (uid >= 0) {
                val pkgs = packageManager.getPackagesForUid(uid)?.toList().orEmpty()
                if (pkgs.isNotEmpty()) {
                    owner.userName = pkgs.first()
                    owner.processPath = pkgs.first()
                    owner.setAndroidPackageNames(AxiomPlatformHelper.StringArray(pkgs))
                }
            }
        } catch (_: Throwable) {
            owner.userId = -1
        }
        return owner
    }

    override fun startNeighborMonitor(listener: NeighborUpdateListener?) {}
    override fun closeNeighborMonitor(listener: NeighborUpdateListener?) {}
    override fun sendNotification(notification: LibboxNotification?) {}
    override fun cancelNotification(identifier: String?, typeID: Int) {}
    override fun registerMyInterface(name: String?) {}
    override fun usePlatformBridge(): Boolean = false
    override fun createBridge(options: BridgeOptions?): BridgeSession = error("bridge unsupported")
    override fun usePlatformShell(): Boolean = false
    override fun checkPlatformShell() = error("shell unsupported")
    override fun openShellSession(
        user: PlatformUser?,
        command: String?,
        environ: StringIterator?,
        term: String?,
        rows: Int,
        cols: Int
    ): ShellSession = error("shell unsupported")

    override fun lookupUser(username: String?): PlatformUser = error("lookupUser unsupported")
    override fun readSystemSSHHostKey(): String = error("not supported")
    override fun lookupSFTPServer(): String = ""
    override fun tailscaleHostname(): String = "axiom-android"

    // ==================== CommandServerHandler Implementation ====================

    override fun serviceStop() {
        worker.execute { stopTunnel(notify = true) }
    }

    override fun serviceReload() {}

    override fun getSystemProxyStatus(): SystemProxyStatus = SystemProxyStatus()

    override fun setSystemProxyEnabled(isEnabled: Boolean) {}

    override fun writeDebugMessage(message: String?) {
        if (!message.isNullOrBlank()) {
            Log.d(TAG, "[libbox] $message")
        }
    }

    override fun connectSSHAgent(): Int = -1

    override fun triggerNativeCrash() {}

    // ==================== Traffic Ticker & Notifications ====================

    private fun startNativeTrafficTicker() {
        stopNativeTrafficTicker()
        val uid = Process.myUid()
        baseTxBytes = TrafficStats.getUidTxBytes(uid).coerceAtLeast(0L)
        baseRxBytes = TrafficStats.getUidRxBytes(uid).coerceAtLeast(0L)
        lastTxBytes = baseTxBytes
        lastRxBytes = baseRxBytes

        tickerFuture = tickerExecutor.scheduleAtFixedRate({
            try {
                if (currentState != "connected") return@scheduleAtFixedRate
                val now = System.currentTimeMillis()
                if (now - lastClashUpdateMs < 1800L) return@scheduleAtFixedRate

                val curTx = TrafficStats.getUidTxBytes(uid).coerceAtLeast(lastTxBytes)
                val curRx = TrafficStats.getUidRxBytes(uid).coerceAtLeast(lastRxBytes)
                val upRate = (curTx - lastTxBytes).coerceAtLeast(0L)
                val downRate = (curRx - lastRxBytes).coerceAtLeast(0L)
                val totalDown = (curRx - baseRxBytes).coerceAtLeast(0L)
                lastTxBytes = curTx
                lastRxBytes = curRx

                updateNotification(
                    title = "AXIOM · $activeNodeName",
                    content = "↑ ${fmtBytes(upRate)}/s   ↓ ${fmtBytes(downRate)}/s  ·  累计 ↓${fmtBytes(totalDown)}"
                )
            } catch (_: Throwable) {
            }
        }, 1L, 1L, TimeUnit.SECONDS)
    }

    private fun stopNativeTrafficTicker() {
        tickerFuture?.cancel(false)
        tickerFuture = null
    }

    private fun fmtBytes(bytes: Long): String {
        if (bytes < 1024L) return "$bytes B"
        val kb = bytes / 1024.0
        if (kb < 1024.0) return String.format("%.1f KB", kb)
        val mb = kb / 1024.0
        if (mb < 1024.0) return String.format("%.2f MB", mb)
        val gb = mb / 1024.0
        return String.format("%.2f GB", gb)
    }

    private fun stopCoreObjectsOnly() {
        val srv = commandServer
        commandServer = null
        if (srv != null) {
            runCatching { srv.closeService() }
            runCatching { srv.close() }
        }
        AxiomNetworkMonitor.stop()
        runCatching { tunPfd?.close() }
        tunPfd = null
    }

    private fun stopTunnel(notify: Boolean) {
        stopNativeTrafficTicker()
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
                "AXIOM 隧道状态与实时网速",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "常驻展示当前连接的代理节点与上下行实时网速"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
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
            .setSmallIcon(R.drawable.ic_stat_axiom)
            .setContentTitle(title)
            .setContentText(content)
            .setSubText("VPN 运行中")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openPending)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "断开连接", stopPending)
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
