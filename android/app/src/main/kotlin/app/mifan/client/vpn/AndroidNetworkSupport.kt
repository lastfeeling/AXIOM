package app.mifan.client.vpn

import android.annotation.SuppressLint
import android.content.Context
import android.net.ConnectivityManager
import android.net.DnsResolver
import android.net.IpPrefix
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.HandlerThread
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import androidx.annotation.RequiresApi
import io.nekohasekai.libbox.ExchangeContext
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NetworkInterface as LibboxNetworkInterface
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.RoutePrefix
import io.nekohasekai.libbox.StringIterator
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InterfaceAddress
import java.net.NetworkInterface
import java.net.UnknownHostException
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Strongly-typed official sing-box-for-android network monitor, interface enumerator,
 * and native Android DnsResolver bridge for libbox v1.14.13.
 */
object AxiomNetworkMonitor {
    private const val TAG = "AxiomNetMonitor"

    @Volatile
    var defaultNetwork: Network? = null
        private set

    private val listeners = CopyOnWriteArraySet<InterfaceUpdateListener>()
    private val physicalChangeCallbacks = CopyOnWriteArraySet<(Map<String, Any>) -> Unit>()
    private val activeClients = AtomicInteger(0)

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var registered = false

    private data class InterfaceSnapshot(
        val netHandle: Long,
        val ifaceName: String,
        val ifaceIdx: Int,
        val isExpensive: Boolean
    )

    @Volatile
    private var lastReportedSnapshot: InterfaceSnapshot? = null

    @Volatile
    private var lastPhysicalSnapshot: Map<String, Any>? = null

    private val callbackThread by lazy {
        HandlerThread("axiom-net-monitor").apply { start() }
    }
    private val callbackHandler by lazy { Handler(callbackThread.looper) }

    private val networkRequest: NetworkRequest = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        .build()

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            defaultNetwork = network
            notifyListeners(network, force = false)
            notifyPhysicalChangeCallbacks(force = false)
        }

        override fun onCapabilitiesChanged(
            network: Network,
            networkCapabilities: NetworkCapabilities
        ) {
            if (!networkCapabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                defaultNetwork = network
                notifyListeners(network, force = false)
                notifyPhysicalChangeCallbacks(force = false)
            }
        }

        override fun onLinkPropertiesChanged(
            network: Network,
            linkProperties: LinkProperties
        ) {
            val ctx = appContext
            val cm = ctx?.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val caps = cm?.getNetworkCapabilities(network)
            if (caps == null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                if (defaultNetwork == null || defaultNetwork == network) {
                    defaultNetwork = network
                    notifyListeners(network, force = false)
                }
                notifyPhysicalChangeCallbacks(force = false)
            }
        }

        override fun onLost(network: Network) {
            if (defaultNetwork == network) {
                val fallback = findBestPhysicalNetwork(appContext)
                defaultNetwork = fallback
                notifyListeners(fallback, force = true)
            }
            notifyPhysicalChangeCallbacks(force = false)
        }
    }

    @Synchronized
    fun start(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        activeClients.incrementAndGet()
        // Synchronously resolve the active physical non-VPN network BEFORE libbox starts!
        defaultNetwork = findBestPhysicalNetwork(ctx)
        if (registered) return
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
                    cm.registerBestMatchingNetworkCallback(
                        networkRequest,
                        networkCallback,
                        callbackHandler
                    )
                }
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.P -> {
                    cm.requestNetwork(networkRequest, networkCallback, callbackHandler)
                }
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> {
                    cm.registerDefaultNetworkCallback(networkCallback, callbackHandler)
                }
                else -> {
                    cm.registerDefaultNetworkCallback(networkCallback)
                }
            }
            registered = true
        } catch (t: Throwable) {
            Log.w(TAG, "BestMatching/requestNetwork failed, falling back to registerDefaultNetworkCallback", t)
            try {
                cm.registerDefaultNetworkCallback(networkCallback)
                registered = true
            } catch (e: Throwable) {
                Log.e(TAG, "Failed to register network callback", e)
            }
        }
    }

    @Synchronized
    fun stop() {
        val remaining = activeClients.decrementAndGet().coerceAtLeast(0)
        activeClients.set(remaining)
        if (remaining > 0 || listeners.isNotEmpty() || physicalChangeCallbacks.isNotEmpty()) return
        val ctx = appContext
        if (registered && ctx != null) {
            try {
                val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                cm?.unregisterNetworkCallback(networkCallback)
            } catch (_: Throwable) {
            }
        }
        registered = false
        lastReportedSnapshot = null
        lastPhysicalSnapshot = null
    }

    fun addListener(newListener: InterfaceUpdateListener) {
        listeners.add(newListener)
        val net = defaultNetwork ?: findBestPhysicalNetwork(appContext).also { defaultNetwork = it }
        notifySingleListener(newListener, net)
    }

    fun removeListener(oldListener: InterfaceUpdateListener) {
        listeners.remove(oldListener)
    }

    fun addPhysicalChangeCallback(callback: (Map<String, Any>) -> Unit) {
        physicalChangeCallbacks.add(callback)
    }

    fun removePhysicalChangeCallback(callback: (Map<String, Any>) -> Unit) {
        physicalChangeCallbacks.remove(callback)
    }

    fun refreshPhysicalNetwork(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        callbackHandler.post {
            val best = findBestPhysicalNetwork(ctx)
            defaultNetwork = best
            notifyListeners(best, force = true)
            notifyPhysicalChangeCallbacks(force = true)
        }
    }

    /**
     * Zero-location-permission snapshot of the underlying non-VPN physical network
     * using ConnectivityManager LinkProperties and NetworkCapabilities only.
     */
    fun queryPhysicalNetworkSnapshot(context: Context): Map<String, Any> {
        val ctx = context.applicationContext
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val net = findBestPhysicalNetwork(ctx)
        val lp = if (net != null && cm != null) {
            runCatching { cm.getLinkProperties(net) }.getOrNull()
        } else {
            null
        }
        val caps = if (net != null && cm != null) {
            runCatching { cm.getNetworkCapabilities(net) }.getOrNull()
        } else {
            null
        }

        val hasPhysicalNetwork = net != null
        val isCellular = caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true
        val isWifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        val isEthernet = caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true
        val interfaceName = lp?.interfaceName ?: ""

        val ips = ArrayList<String>()
        val cidrs = ArrayList<String>()
        if (lp != null) {
            for (la in lp.linkAddresses) {
                val addr = la.address
                if (addr !is Inet4Address) continue
                val host = addr.hostAddress ?: continue
                if (addr.isLoopbackAddress ||
                    host.startsWith("127.") ||
                    host.startsWith("172.19.") ||
                    host.startsWith("198.18.")
                ) {
                    continue
                }
                if (!ips.contains(host)) {
                    ips.add(host)
                }
                val cidr = "$host/${la.prefixLength}"
                if (!cidrs.contains(cidr)) {
                    cidrs.add(cidr)
                }
            }
        }

        val gateways = lp?.routes
            ?.filter { it.destination.prefixLength == 0 }
            ?.mapNotNull { it.gateway?.hostAddress?.substringBefore('%')?.trim() }
            ?.filter { it.isNotBlank() && it != "0.0.0.0" && it != "::" }
            ?.distinct()
            ?: emptyList()

        val networkKey = if (isCellular) {
            "cellular"
        } else if (gateways.isNotEmpty() || ips.isNotEmpty()) {
            "gw:${gateways.sorted().joinToString(",")}|ip:${ips.sorted().joinToString(",")}"
        } else {
            "offline"
        }

        return mapOf(
            "hasPhysicalNetwork" to hasPhysicalNetwork,
            "isCellular" to isCellular,
            "isWifi" to isWifi,
            "isEthernet" to isEthernet,
            "interfaceName" to interfaceName,
            "ips" to ips,
            "cidrs" to cidrs,
            "gateways" to gateways,
            "networkKey" to networkKey
        )
    }

    fun findBestPhysicalNetwork(context: Context?): Network? {
        val ctx = context ?: return null
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return null
        val active = cm.activeNetwork
        if (active != null) {
            val caps = cm.getNetworkCapabilities(active)
            if (caps != null &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            ) {
                return active
            }
        }
        @Suppress("DEPRECATION")
        val all = cm.allNetworks
        var best: Network? = null
        for (net in all) {
            val caps = cm.getNetworkCapabilities(net) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                return net
            }
            if (best == null) best = net
        }
        return best
    }

    private fun resolveInterfaceSnapshot(network: Network?): InterfaceSnapshot? {
        val ctx = appContext ?: return null
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return null
        if (network == null) {
            return InterfaceSnapshot(-1L, "", -1, false)
        }
        for (attempt in 0 until 6) {
            val lp = cm.getLinkProperties(network)
            val ifaceName = lp?.interfaceName
            if (ifaceName.isNullOrBlank()) {
                Thread.sleep(60)
                continue
            }
            val ifaceIdx = try {
                NetworkInterface.getByName(ifaceName)?.index ?: -1
            } catch (_: Throwable) {
                -1
            }
            if (ifaceIdx < 0) {
                Thread.sleep(60)
                continue
            }
            val caps = cm.getNetworkCapabilities(network)
            val isExpensive =
                caps != null && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            return InterfaceSnapshot(network.networkHandle, ifaceName, ifaceIdx, isExpensive)
        }
        return null
    }

    private fun notifySingleListener(target: InterfaceUpdateListener, network: Network?) {
        val snap = resolveInterfaceSnapshot(network) ?: return
        try {
            target.updateDefaultInterface(snap.ifaceName, snap.ifaceIdx, snap.isExpensive, false)
        } catch (t: Throwable) {
            Log.w(TAG, "updateDefaultInterface error: ${t.message}")
        }
    }

    private fun notifyListeners(network: Network?, force: Boolean) {
        if (listeners.isEmpty()) return
        val snap = resolveInterfaceSnapshot(network) ?: return
        if (!force && snap == lastReportedSnapshot) return
        lastReportedSnapshot = snap
        for (l in listeners) {
            try {
                l.updateDefaultInterface(snap.ifaceName, snap.ifaceIdx, snap.isExpensive, false)
            } catch (t: Throwable) {
                Log.w(TAG, "updateDefaultInterface error: ${t.message}")
            }
        }
    }

    private fun notifyPhysicalChangeCallbacks(force: Boolean) {
        if (physicalChangeCallbacks.isEmpty()) return
        val ctx = appContext ?: return
        val snapshot = runCatching { queryPhysicalNetworkSnapshot(ctx) }.getOrNull() ?: return
        if (!force && snapshot == lastPhysicalSnapshot) return
        lastPhysicalSnapshot = snapshot
        for (cb in physicalChangeCallbacks) {
            try {
                cb(snapshot)
            } catch (t: Throwable) {
                Log.w(TAG, "physicalChangeCallback error: ${t.message}")
            }
        }
    }
}

/**
 * Native Android DnsResolver bridge for sing-box `type: "local"` DNS server.
 * Resolves directly on the underlying physical Wi-Fi / Cellular network, bypassing VPN TUN loops.
 */
object AxiomLocalResolver : LocalDNSTransport {
    private val dnsExecutor = Executors.newCachedThreadPool()

    override fun raw(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    @RequiresApi(Build.VERSION_CODES.Q)
    override fun exchange(ctx: ExchangeContext, message: ByteArray) {
        val network = AxiomNetworkMonitor.defaultNetwork
            ?: error("missing default physical network for raw DNS")
        val latch = CountDownLatch(1)
        val signal = CancellationSignal()
        var failure: Throwable? = null

        ctx.onCancel {
            signal.cancel()
            latch.countDown()
        }

        DnsResolver.getInstance().rawQuery(
            network,
            message,
            DnsResolver.FLAG_NO_RETRY,
            dnsExecutor,
            signal,
            object : DnsResolver.Callback<ByteArray> {
                override fun onAnswer(answer: ByteArray, rcode: Int) {
                    try {
                        if (rcode == 0) {
                            ctx.rawSuccess(answer)
                        } else {
                            ctx.errorCode(rcode)
                        }
                    } finally {
                        latch.countDown()
                    }
                }

                override fun onError(error: DnsResolver.DnsException) {
                    try {
                        val cause = error.cause
                        if (cause is ErrnoException) {
                            ctx.errnoCode(cause.errno)
                        } else {
                            failure = error
                        }
                    } finally {
                        latch.countDown()
                    }
                }
            }
        )

        latch.await(5, TimeUnit.SECONDS)
        failure?.let { throw it }
    }

    override fun lookup(ctx: ExchangeContext, networkName: String, domain: String) {
        val network = AxiomNetworkMonitor.defaultNetwork
            ?: error("missing default physical network for DNS lookup")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val latch = CountDownLatch(1)
            val signal = CancellationSignal()
            var failure: Throwable? = null

            ctx.onCancel {
                signal.cancel()
                latch.countDown()
            }

            val callback = object : DnsResolver.Callback<Collection<InetAddress>> {
                override fun onAnswer(answer: Collection<InetAddress>, rcode: Int) {
                    try {
                        if (rcode == 0) {
                            val addrs = answer.mapNotNull { it.hostAddress }.joinToString("\n")
                            ctx.success(addrs)
                        } else {
                            ctx.errorCode(rcode)
                        }
                    } finally {
                        latch.countDown()
                    }
                }

                override fun onError(error: DnsResolver.DnsException) {
                    try {
                        val cause = error.cause
                        if (cause is ErrnoException) {
                            ctx.errnoCode(cause.errno)
                        } else {
                            failure = error
                        }
                    } finally {
                        latch.countDown()
                    }
                }
            }

            val type = when {
                networkName.endsWith("4") -> DnsResolver.TYPE_A
                networkName.endsWith("6") -> DnsResolver.TYPE_AAAA
                else -> null
            }

            if (type != null) {
                DnsResolver.getInstance().query(
                    network,
                    domain,
                    type,
                    DnsResolver.FLAG_NO_RETRY,
                    dnsExecutor,
                    signal,
                    callback
                )
            } else {
                DnsResolver.getInstance().query(
                    network,
                    domain,
                    DnsResolver.FLAG_NO_RETRY,
                    dnsExecutor,
                    signal,
                    callback
                )
            }

            latch.await(5, TimeUnit.SECONDS)
            failure?.let { throw it }
        } else {
            try {
                val addrs = network.getAllByName(domain).mapNotNull { it.hostAddress }.joinToString("\n")
                ctx.success(addrs)
            } catch (_: UnknownHostException) {
                ctx.errorCode(3) // NXDOMAIN
            }
        }
    }
}

object AxiomPlatformHelper {
    private const val TAG = "AxiomPlatformHelper"

    class StringArray(private val list: List<String>) : StringIterator {
        private var idx = 0
        override fun len(): Int = list.size
        override fun hasNext(): Boolean = idx < list.size
        override fun next(): String = list[idx++]
    }

    class InterfaceArray(private val list: List<LibboxNetworkInterface>) : NetworkInterfaceIterator {
        private var idx = 0
        override fun hasNext(): Boolean = idx < list.size
        override fun next(): LibboxNetworkInterface = list[idx++]
    }

    @Suppress("DEPRECATION")
    fun enumerateInterfaces(context: Context): NetworkInterfaceIterator {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return InterfaceArray(emptyList())
        val networks = cm.allNetworks
        val sysIfaces = try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        } catch (_: Throwable) {
            emptyList()
        }

        val result = mutableListOf<LibboxNetworkInterface>()
        for (net in networks) {
            val lp = cm.getLinkProperties(net) ?: continue
            val caps = cm.getNetworkCapabilities(net) ?: continue
            val ifaceName = lp.interfaceName ?: continue
            val sysIface = sysIfaces.find { it.name == ifaceName } ?: continue

            val boxIface = LibboxNetworkInterface()
            boxIface.name = ifaceName
            boxIface.index = sysIface.index
            runCatching { boxIface.mtu = sysIface.mtu }

            boxIface.dnsServer = StringArray(lp.dnsServers.mapNotNull { it.hostAddress })
            boxIface.gateway = StringArray(
                lp.routes
                    .filter { it.destination.prefixLength == 0 }
                    .mapNotNull { it.gateway }
                    .filterNot { it.isAnyLocalAddress }
                    .mapNotNull { it.hostAddress }
            )
            boxIface.type = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
                else -> Libbox.InterfaceTypeOther
            }
            boxIface.addresses = StringArray(sysIface.interfaceAddresses.map { it.toCidrPrefix() })

            var flags = 0
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                flags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
            }
            if (sysIface.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
            if (sysIface.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
            runCatching {
                if (sysIface.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST
            }
            boxIface.flags = flags
            boxIface.metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            result.add(boxIface)
        }
        Log.d(TAG, "enumerateInterfaces returned ${result.size} interfaces: ${result.map { it.name }}")
        return InterfaceArray(result)
    }

    private fun InterfaceAddress.toCidrPrefix(): String {
        return if (address is Inet6Address) {
            "${Inet6Address.getByAddress(address.address).hostAddress}/$networkPrefixLength"
        } else {
            "${address.hostAddress}/$networkPrefixLength"
        }
    }

    @SuppressLint("NewApi")
    fun RoutePrefix.toIpPrefixCompat(): IpPrefix {
        return IpPrefix(InetAddress.getByName(address()), prefix())
    }
}
