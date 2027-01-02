package app.mifan.client.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import app.mifan.client.MainActivity
import app.mifan.client.R
import app.mifan.client.vpn.AxiomPlatformHelper.toIpPrefixCompat
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification as LibboxNotification
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Strongly-typed foreground Android VpnService implementing official sing-box v1.14.13
 * `PlatformInterface` + `CommandServerHandler` + SFA `CommandClient(CommandStatus)` +
 * FlClash `SCREEN_OFF / USER_PRESENT` zero-wakeup & `distinctUntilChanged` notification design.
 */
class MifanVpnService : VpnService(), PlatformInterface, CommandServerHandler {

    companion object {
        private const val TAG = "AxiomVpnService"
        private const val CHANNEL_ID = "axiom_vpn_status_v2"
        private const val NOTIFICATION_ID = 1001
        private const val LAST_SESSION_FILE = "last_vpn_session.json"

        const val ACTION_START = "app.mifan.client.vpn.ACTION_START"
        const val ACTION_STOP = "app.mifan.client.vpn.ACTION_STOP"
        const val ACTION_UPDATE_TRAFFIC = "app.mifan.client.vpn.ACTION_UPDATE_TRAFFIC"
        const val ACTION_UPDATE_NODE = "app.mifan.client.vpn.ACTION_UPDATE_NODE"
        const val ACTION_UPDATE_L10N = "app.mifan.client.vpn.ACTION_UPDATE_L10N"

        const val EXTRA_CONFIG_JSON = "configJson"
        const val EXTRA_NODE_NAME = "nodeDisplayName"
        const val EXTRA_PER_APP_MODE = "perAppMode"
        const val EXTRA_PER_APP_PACKAGES = "perAppPackages"
        const val EXTRA_SPEED_TEXT = "speedText"
        const val EXTRA_TOTAL_TEXT = "totalText"
        const val EXTRA_CLASH_PORT = "clashApiPort"
        const val EXTRA_CLASH_SECRET = "clashSecret"
        const val EXTRA_MIXED_PORT = "mixedPort"
        const val EXTRA_PROBE_PORT = "probePort"
        const val EXTRA_GROUP_ID = "groupId"

        @Volatile
        var currentState: String = "disconnected"
            private set

        @Volatile
        var currentNodeName: String = "AXIOM"
            private set

        @Volatile
        var statusListener: ((state: String, message: String?) -> Unit)? = null

        @Volatile
        private var libboxInitialized = false

        fun hasSavedSession(context: Context): Boolean {
            return runCatching {
                val file = File(context.applicationContext.filesDir, LAST_SESSION_FILE)
                file.exists() && file.length() > 32L
            }.getOrDefault(false)
        }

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
    private val statusIoExecutor = Executors.newSingleThreadExecutor()

    private val tunPfdRef = AtomicReference<ParcelFileDescriptor?>(null)
    private val commandServerRef = AtomicReference<CommandServer?>(null)
    private val statusClientRef = AtomicReference<CommandClient?>(null)
    private val powerMemoryGuardRef = AtomicReference<AxiomPowerMemoryGuard?>(null)
    private val statusEpoch = AtomicInteger(0)

    private val uidPackagesCache = ConcurrentHashMap<Int, List<String>>()

    @Volatile
    private var isDozeSuspended: Boolean = false

    @Volatile
    private var activeNodeName: String = "AXIOM"

    @Volatile
    private var lastSpeedSummary: String = "↑ 0 B/s   ↓ 0 B/s"

    @Volatile
    private var lastNotifTitle: String = ""

    @Volatile
    private var lastNotifContent: String = ""

    @Volatile
    private var screenReceiverRegistered = false

    @Volatile
    private var networkMonitorAcquired = false

    @Volatile
    private var lastUplinkBytes: Long = 0L

    @Volatile
    private var lastDownlinkBytes: Long = 0L

    @Volatile
    private var lastTotalDownBytes: Long = -1L

    private var perAppMode: String = "off"
    private var perAppPackages: List<String> = emptyList()
    private var activeClashPort: Int = 9090
    private var activeClashSecret: String = ""
    private var activeMixedPort: Int = 10808
    private var activeProbePort: Int = 0
    private var activeGroupId: String = ""

    private val recentFailureLogs = ArrayDeque<Triple<Long, String, String>>(128)
    @Volatile
    private var lastLogPersistMs: Long = 0L

    private val notificationManager by lazy {
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }

    private val openPendingIntent: PendingIntent by lazy {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private val stopPendingIntent: PendingIntent by lazy {
        val stopIntent = Intent(this, MifanVpnService::class.java).apply {
            action = ACTION_STOP
        }
        PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private val notifLock = Any()

    private fun newNotificationBuilder(): NotificationCompat.Builder {
        val labels = AxiomNativeL10n.get(this)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_axiom)
            .setSubText(labels.vpnActive)
            .setOngoing(true)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openPendingIntent)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                labels.disconnect,
                stopPendingIntent
            )
    }

    private val screenStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (currentState != "connected") return
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    // Disconnect libbox StatusClient so BOTH Go core ticker and SystemUI stop completely (0 wakeups)
                    disconnectStatusClient()
                }
                Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT -> {
                    // Refresh title/speed on unlock (handles ROMs like vivo/HyperOS that drop keyguard updates)
                    lastNotifTitle = ""
                    lastNotifContent = ""
                    updateNotificationIfChanged(
                        title = "AXIOM · $activeNodeName",
                        content = lastSpeedSummary
                    )
                    connectStatusClientIfInteractive()
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                runOnWorker { stopTunnel(notify = true) }
                return START_NOT_STICKY
            }

            ACTION_UPDATE_NODE -> {
                val newName = intent.getStringExtra(EXTRA_NODE_NAME)
                if (!newName.isNullOrBlank() && newName != activeNodeName) {
                    activeNodeName = newName
                    currentNodeName = newName
                    if (currentState == "connected") {
                        AxiomVpnIpc.publishStateFromVpnProcess(
                            context = this,
                            state = currentState,
                            message = null,
                            nodeName = activeNodeName,
                            clashApiPort = activeClashPort,
                            clashSecret = activeClashSecret,
                            mixedPort = activeMixedPort,
                            probePort = activeProbePort,
                            groupId = activeGroupId
                        )
                    }
                    AxiomTileService.requestUpdate(this)
                    if (currentState == "connected" && isScreenInteractive()) {
                        updateNotificationIfChanged(
                            title = "AXIOM · $activeNodeName",
                            content = lastSpeedSummary
                        )
                    }
                }
                return START_NOT_STICKY
            }

            ACTION_UPDATE_L10N -> {
                AxiomNativeL10n.reload(this)
                ensureNotificationChannel()
                AxiomTileService.requestUpdate(this)
                if (currentState == "connected") {
                    if (lastTotalDownBytes >= 0L) {
                        val labels = AxiomNativeL10n.get(this)
                        val up = Libbox.formatBytes(lastUplinkBytes)
                        val down = Libbox.formatBytes(lastDownlinkBytes)
                        val totalDown = Libbox.formatBytes(lastTotalDownBytes)
                        lastSpeedSummary = "↑ $up/s   ↓ $down/s  ·  ${labels.totalPrefix} ↓$totalDown"
                    }
                    lastNotifTitle = ""
                    lastNotifContent = ""
                    updateNotificationIfChanged(
                        title = "AXIOM · $activeNodeName",
                        content = lastSpeedSummary
                    )
                }
                return START_NOT_STICKY
            }

            ACTION_UPDATE_TRAFFIC -> {
                val newNode = intent.getStringExtra(EXTRA_NODE_NAME)
                if (!newNode.isNullOrBlank()) {
                    activeNodeName = newNode
                    currentNodeName = newNode
                }
                val speed = intent.getStringExtra(EXTRA_SPEED_TEXT) ?: ""
                val total = intent.getStringExtra(EXTRA_TOTAL_TEXT) ?: ""
                if (currentState == "connected" && speed.isNotEmpty() && isScreenInteractive()) {
                    val summary = if (total.isNotEmpty()) "$speed  ·  $total" else speed
                    lastSpeedSummary = summary
                    updateNotificationIfChanged(
                        title = "AXIOM · $activeNodeName",
                        content = summary
                    )
                }
                return START_NOT_STICKY
            }

            ACTION_START, SERVICE_INTERFACE, null -> {
                AxiomNativeL10n.reload(this)
                var configJson = AxiomVpnIpc.consumeStagedLaunchConfig(this)
                    ?: intent?.getStringExtra(EXTRA_CONFIG_JSON)
                if (!configJson.isNullOrBlank()) {
                    activeNodeName = intent?.getStringExtra(EXTRA_NODE_NAME) ?: "AXIOM"
                    perAppMode = intent?.getStringExtra(EXTRA_PER_APP_MODE) ?: "off"
                    perAppPackages =
                        intent?.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList()
                    activeClashPort = intent?.getIntExtra(EXTRA_CLASH_PORT, 9090) ?: 9090
                    activeClashSecret = intent?.getStringExtra(EXTRA_CLASH_SECRET) ?: ""
                    activeMixedPort = intent?.getIntExtra(EXTRA_MIXED_PORT, 10808) ?: 10808
                    activeProbePort = intent?.getIntExtra(EXTRA_PROBE_PORT, 0) ?: 0
                    activeGroupId = intent?.getStringExtra(EXTRA_GROUP_ID) ?: ""
                    saveSessionSnapshot(configJson)
                } else {
                    // System restart (START_STICKY) or Quick Settings tile start: restore last saved session
                    val restored = loadSessionSnapshot()
                    if (restored != null) {
                        configJson = restored.first
                        activeNodeName = restored.second
                    }
                }

                if (configJson.isNullOrBlank()) {
                    emitState("error", "Invalid sing-box configuration")
                    stopSelf()
                    return START_NOT_STICKY
                }

                currentNodeName = activeNodeName
                lastNotifTitle = ""
                lastNotifContent = ""
                lastTotalDownBytes = -1L
                ensureNotificationChannel()
                startForegroundCompat(
                    buildNotificationLocked(
                        title = "AXIOM · $activeNodeName",
                        content = AxiomNativeL10n.get(this).connecting
                    )
                )
                val finalCfg = configJson
                runOnWorker { startTunnelInternal(finalCfg) }
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW) {
            uidPackagesCache.clear()
            val maxLogs = if (level >= TRIM_MEMORY_COMPLETE) 16 else 48
            trimRecentFailureLogs(maxLogs)
        }
    }

    override fun onRevoke() {
        runOnWorker { stopTunnel(notify = true) }
        super.onRevoke()
    }

    override fun onDestroy() {
        uninstallPowerMemoryGuard()
        unregisterScreenReceiver()
        disconnectStatusClient()
        if (currentState != "disconnected") {
            emitState("disconnected", "VPN service stopped")
        }
        // Tear down Go CommandServer asynchronously if called on main thread to prevent ANR
        val hasActiveCore = commandServerRef.get() != null || tunPfdRef.get() != null
        if (hasActiveCore) {
            Thread { stopCoreObjectsOnly() }.start()
        }
        worker.shutdownNow()
        statusIoExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun runOnWorker(task: () -> Unit) {
        try {
            worker.execute(task)
        } catch (_: Throwable) {
            Thread(task).start()
        }
    }

    private fun saveSessionSnapshot(configJson: String) {
        runCatching {
            val file = File(filesDir, LAST_SESSION_FILE)
            val meta = "$activeClashPort|$activeClashSecret|$activeMixedPort|$activeProbePort|$activeGroupId"
            val header = "$activeNodeName\n$perAppMode\n${perAppPackages.joinToString(",")}\n$meta\n"
            file.writeText(header + configJson)
        }
    }

    private fun loadSessionSnapshot(): Pair<String, String>? {
        return runCatching {
            val file = File(filesDir, LAST_SESSION_FILE)
            if (!file.exists()) return null
            val text = file.readText()
            val lines = text.split("\n", limit = 5)
            if (lines.size < 4) return null
            perAppMode = lines[1].ifBlank { "off" }
            perAppPackages = if (lines[2].isBlank()) emptyList() else lines[2].split(",")
            // Backward-compatible with older 4-line snapshots
            val cfgBody: String
            if (lines.size == 5 && !lines[3].trimStart().startsWith("{")) {
                val metaParts = lines[3].split("|", limit = 5)
                if (metaParts.size >= 5) {
                    activeClashPort = metaParts[0].toIntOrNull() ?: 9090
                    activeClashSecret = metaParts[1]
                    activeMixedPort = metaParts[2].toIntOrNull() ?: 10808
                    activeProbePort = metaParts[3].toIntOrNull() ?: 0
                    activeGroupId = metaParts[4]
                }
                cfgBody = lines[4]
            } else {
                cfgBody = text.split("\n", limit = 4).getOrNull(3) ?: ""
            }
            if (cfgBody.isBlank()) return null
            Pair(cfgBody, lines[0].ifBlank { "AXIOM" })
        }.getOrNull()
    }

    private fun startTunnelInternal(configJson: String) {
        disconnectStatusClient()
        stopCoreObjectsOnly()
        uidPackagesCache.clear()
        synchronized(recentFailureLogs) { recentFailureLogs.clear() }
        AxiomVpnIpc.clearRecentVpnLogs(this)
        AxiomVpnIpc.publishTailscaleAuthUrl(this, null)
        emitState("connecting", "Starting sing-box VPN tunnel...")

        try {
            ensureLibboxSetupStatic(applicationContext)
            // Start monitoring physical non-VPN network ONCE per VPN lifecycle (strictly paired with stopCoreObjectsOnly)
            acquireNetworkMonitorOnce()

            val version = runCatching { Libbox.version() }.getOrDefault("1.14")
            val server = CommandServer(this, this)
            server.start()
            server.startOrReloadService(configJson, OverrideOptions())

            commandServerRef.set(server)
            lastSpeedSummary = "↑ 0 B/s   ↓ 0 B/s"
            emitState("connected", "AXIOM tunnel connected ($activeNodeName · sing-box $version)")
            updateNotificationIfChanged(
                title = "AXIOM · $activeNodeName",
                content = lastSpeedSummary
            )
            registerScreenReceiver()
            installPowerMemoryGuard()
            connectStatusClientIfInteractive()
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to start libbox service", t)
            stopCoreObjectsOnly()
            emitState("error", "Core startup failed: ${t.message ?: t.javaClass.simpleName}")
            stopSelf()
        }
    }

    // ==================== SFA CommandClient + FlClash Screen-Off Gate ====================

    private fun isScreenInteractive(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        return pm?.isInteractive ?: true
    }

    private fun areNotificationsPermitted(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return notificationManager.areNotificationsEnabled()
        }
        return true
    }

    private fun registerScreenReceiver() {
        if (screenReceiverRegistered) return
        try {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(screenStateReceiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                registerReceiver(screenStateReceiver, filter)
            }
            screenReceiverRegistered = true
        } catch (t: Throwable) {
            Log.w(TAG, "registerScreenReceiver error: ${t.message}")
        }
    }

    private fun unregisterScreenReceiver() {
        if (!screenReceiverRegistered) return
        screenReceiverRegistered = false
        runCatching { unregisterReceiver(screenStateReceiver) }
    }

    private fun trimRecentFailureLogs(maxEntries: Int) {
        val cap = maxEntries.coerceAtLeast(0)
        synchronized(recentFailureLogs) {
            while (recentFailureLogs.size > cap) {
                recentFailureLogs.removeFirst()
            }
        }
    }

    private fun installPowerMemoryGuard() {
        isDozeSuspended = false
        val existing = powerMemoryGuardRef.get()
        if (existing != null) {
            existing.install()
            return
        }
        val guard = AxiomPowerMemoryGuard(
            context = applicationContext,
            onEnterDozeSuspend = {
                isDozeSuspended = true
                disconnectStatusClient()
                trimRecentFailureLogs(32)
                uidPackagesCache.clear()
                runCatching { Runtime.getRuntime().gc() }
            },
            onExitDozeResume = {
                isDozeSuspended = false
                AxiomNetworkMonitor.refreshPhysicalNetwork(applicationContext)
                connectStatusClientIfInteractive()
            },
            onMemoryTrimRequested = { aggressive ->
                uidPackagesCache.clear()
                trimRecentFailureLogs(if (aggressive) 16 else 48)
                runCatching { Runtime.getRuntime().gc() }
            }
        )
        if (powerMemoryGuardRef.compareAndSet(null, guard)) {
            guard.install()
        } else {
            powerMemoryGuardRef.get()?.install()
        }
    }

    private fun uninstallPowerMemoryGuard() {
        isDozeSuspended = false
        powerMemoryGuardRef.getAndSet(null)?.uninstall()
    }

    private fun connectStatusClientIfInteractive() {
        if (currentState != "connected" || isDozeSuspended || !isScreenInteractive()) {
            return
        }
        val epoch = statusEpoch.incrementAndGet()
        val prev = statusClientRef.getAndSet(null)
        try {
            statusIoExecutor.execute {
                if (prev != null) {
                    runCatching { prev.disconnect() }
                }
                if (statusEpoch.get() != epoch || currentState != "connected" || isDozeSuspended || !isScreenInteractive()) {
                    return@execute
                }
                try {
                    val opts = CommandClientOptions().apply {
                        addCommand(Libbox.CommandStatus)
                        addCommand(Libbox.CommandLog)
                        // 1.5s interval in Go nanoseconds: crisp live feedback with 33% fewer IPC wakes than 1s
                        statusInterval = 1_500_000_000L
                    }
                    val client = CommandClient(StatusClientHandler(epoch), opts)
                    client.connect()
                    if (statusEpoch.get() == epoch && currentState == "connected" && !isDozeSuspended && isScreenInteractive()) {
                        statusClientRef.set(client)
                    } else {
                        runCatching { client.disconnect() }
                    }
                } catch (e: Throwable) {
                    Log.d(TAG, "Status CommandClient connect skipped: ${e.message}")
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun disconnectStatusClient() {
        statusEpoch.incrementAndGet()
        val prev = statusClientRef.getAndSet(null) ?: return
        try {
            statusIoExecutor.execute {
                runCatching { prev.disconnect() }
            }
        } catch (_: Throwable) {
            Thread { runCatching { prev.disconnect() } }.start()
        }
    }

    private inner class StatusClientHandler(private val epoch: Int) : CommandClientHandler {
        override fun connected() {}
        override fun disconnected(message: String?) {}
        override fun clearLogs() {}
        override fun setDefaultLogLevel(level: Int) {}
        override fun initializeClashMode(modeList: StringIterator?, currentMode: String?) {}
        override fun updateClashMode(newMode: String?) {}
        override fun writeLogs(messageList: LogIterator?) {
            if (messageList == null || statusEpoch.get() != epoch) return
            var appended = false
            val now = System.currentTimeMillis()
            synchronized(recentFailureLogs) {
                while (messageList.hasNext()) {
                    val entry = runCatching { messageList.next() }.getOrNull() ?: continue
                    val msg = entry.message?.trim() ?: continue
                    if (msg.isEmpty()) continue
                    val authIdx = msg.indexOf("Waiting for authentication:", ignoreCase = true)
                    if (authIdx >= 0) {
                        val urlPart = msg.substring(authIdx + "Waiting for authentication:".length)
                            .trim()
                            .trimEnd(']', ')', '"', ',', '.', ';')
                        if (urlPart.startsWith("http://") || urlPart.startsWith("https://")) {
                            AxiomVpnIpc.publishTailscaleAuthUrl(this@MifanVpnService, urlPart)
                        }
                    } else if (msg.contains("tailscale", ignoreCase = true) &&
                        msg.contains("updated ", ignoreCase = true) &&
                        msg.contains(" routes", ignoreCase = true) &&
                        msg.contains(" hosts", ignoreCase = true)
                    ) {
                        AxiomVpnIpc.publishTailscaleAuthUrl(this@MifanVpnService, "__READY__")
                    }
                    val lvlInt = entry.level
                    val isWarnOrErr = lvlInt <= 3 ||
                        msg.contains("ERROR", ignoreCase = true) ||
                        msg.contains("WARN", ignoreCase = true) ||
                        msg.contains("unreachable", ignoreCase = true) ||
                        msg.contains("timeout", ignoreCase = true) ||
                        msg.contains("reject", ignoreCase = true) ||
                        msg.contains("failed", ignoreCase = true)
                    if (!isWarnOrErr) continue
                    val lvlStr = if (lvlInt <= 2 || msg.contains("ERROR", ignoreCase = true)) "error" else "warn"
                    recentFailureLogs.addLast(Triple(now, lvlStr, msg))
                    while (recentFailureLogs.size > 120) {
                        recentFailureLogs.removeFirst()
                    }
                    appended = true
                }
                if (appended && now - lastLogPersistMs >= 1500L) {
                    lastLogPersistMs = now
                    AxiomVpnIpc.saveRecentVpnLogs(this@MifanVpnService, recentFailureLogs.toList())
                }
            }
        }
        override fun writeGroups(message: OutboundGroupIterator?) {}
        override fun writeOutbounds(message: OutboundGroupItemIterator?) {}
        override fun writeConnectionEvents(events: ConnectionEvents?) {}

        override fun writeStatus(message: StatusMessage?) {
            if (message == null || statusEpoch.get() != epoch) return
            if (currentState != "connected" || isDozeSuspended || !isScreenInteractive()) return
            lastUplinkBytes = message.uplink
            lastDownlinkBytes = message.downlink
            lastTotalDownBytes = message.downlinkTotal
            val up = Libbox.formatBytes(message.uplink)
            val down = Libbox.formatBytes(message.downlink)
            val totalDown = Libbox.formatBytes(message.downlinkTotal)
            val totalPrefix = AxiomNativeL10n.get(this@MifanVpnService).totalPrefix
            val summary = "↑ $up/s   ↓ $down/s  ·  $totalPrefix ↓$totalDown"
            lastSpeedSummary = summary
            updateNotificationIfChanged(
                title = "AXIOM · $activeNodeName",
                content = summary
            )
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

        // Inherit metered status from the underlying Wi-Fi / Cellular network so Android
        // will not run unmetered-only Play updates or cloud backups over mobile data!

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
        // Do NOT force an IPv6 TUN address when sing-box config has ipv6Enabled=false:
        // advertising a fake IPv6 route on IPv4-only Wi-Fi causes apps with HTTPDNS
        // (e.g., Douyin TTNet) to dial unreachable IPv6 CDN addresses (`network is unreachable`).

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

                if (hasV6Addr) {
                    val r6 = options.inet6RouteAddress
                    if (r6.hasNext()) {
                        while (r6.hasNext()) {
                            builder.addRoute(r6.next().toIpPrefixCompat())
                        }
                    } else {
                        builder.addRoute("::", 0)
                    }
                }

                val ex4 = options.inet4RouteExcludeAddress
                while (ex4.hasNext()) {
                    runCatching { builder.excludeRoute(ex4.next().toIpPrefixCompat()) }
                }

                if (hasV6Addr) {
                    val ex6 = options.inet6RouteExcludeAddress
                    while (ex6.hasNext()) {
                        runCatching { builder.excludeRoute(ex6.next().toIpPrefixCompat()) }
                    }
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

                if (hasV6Addr) {
                    var addedV6 = false
                    val r6 = options.inet6RouteRange
                    while (r6.hasNext()) {
                        val p = r6.next()
                        builder.addRoute(p.address(), p.prefix())
                        addedV6 = true
                    }
                    if (!addedV6) {
                        builder.addRoute("::", 0)
                    }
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
            ?: error("Android VpnService.Builder.establish() returned null")
        tunPfdRef.getAndSet(pfd)?.let { old -> runCatching { old.close() } }
        Log.i(TAG, "TUN established fd=${pfd.fd}, mtu=$mtu")
        return pfd.fd
    }

    private fun acquireNetworkMonitorOnce() {
        if (!networkMonitorAcquired) {
            networkMonitorAcquired = true
            AxiomNetworkMonitor.start(applicationContext)
        }
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        acquireNetworkMonitorOnce()
        AxiomNetworkMonitor.addListener(listener)
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        AxiomNetworkMonitor.removeListener(listener)
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        return AxiomPlatformHelper.enumerateInterfaces(applicationContext)
    }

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
                val pkgs = uidPackagesCache.getOrPut(uid) {
                    packageManager.getPackagesForUid(uid)?.toList().orEmpty()
                }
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
    override fun sendNotification(notification: LibboxNotification?) {
        val openUrl = notification?.openURL?.trim() ?: ""
        if (openUrl.startsWith("http://") || openUrl.startsWith("https://")) {
            AxiomVpnIpc.publishTailscaleAuthUrl(this, openUrl)
        }
    }
    override fun cancelNotification(identifier: String?, typeID: Int) {
        if (identifier == "tailscale-authentication") {
            AxiomVpnIpc.publishTailscaleAuthUrl(this, "__READY__")
        }
    }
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
        runOnWorker { stopTunnel(notify = true) }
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

    // ==================== Core Teardown & Deduplicated Notifications ====================

    private fun stopCoreObjectsOnly() {
        uninstallPowerMemoryGuard()
        val srv = commandServerRef.getAndSet(null)
        if (srv != null) {
            runCatching { srv.closeService() }
            runCatching { srv.close() }
        }
        val pfd = tunPfdRef.getAndSet(null)
        if (pfd != null) {
            runCatching { pfd.close() }
        }
        if (networkMonitorAcquired) {
            networkMonitorAcquired = false
            AxiomNetworkMonitor.stop()
        }
    }

    private fun stopTunnel(notify: Boolean) {
        unregisterScreenReceiver()
        disconnectStatusClient()
        stopCoreObjectsOnly()
        AxiomVpnIpc.publishTailscaleAuthUrl(this, null)
        if (notify) {
            emitState("disconnected", "VPN tunnel disconnected")
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun emitState(state: String, message: String?) {
        currentState = state
        statusListener?.invoke(state, message)
        AxiomVpnIpc.publishStateFromVpnProcess(
            context = this,
            state = state,
            message = message,
            nodeName = activeNodeName,
            clashApiPort = activeClashPort,
            clashSecret = activeClashSecret,
            mixedPort = activeMixedPort,
            probePort = activeProbePort,
            groupId = activeGroupId
        )
        AxiomTileService.requestUpdate(this)
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val labels = AxiomNativeL10n.get(this)
            val channel = NotificationChannel(
                CHANNEL_ID,
                labels.channelName,
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = labels.channelDesc
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun buildNotificationLocked(title: String, content: String): Notification {
        synchronized(notifLock) {
            lastNotifTitle = title
            lastNotifContent = content
            return newNotificationBuilder()
                .setContentTitle(title)
                .setContentText(content)
                .build()
        }
    }

    private fun updateNotificationIfChanged(title: String, content: String) {
        if (title == lastNotifTitle && content == lastNotifContent) return
        if (!areNotificationsPermitted()) return
        val notif = buildNotificationLocked(title, content)
        notificationManager.notify(NOTIFICATION_ID, notif)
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
