package app.mifan.client.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Parcel
import android.os.PowerManager
import android.util.Log

/**
 * Coordinates Android Doze deep-idle hibernation and domestic ROM (Xiaomi HyperOS,
 * OPPO ColorOS, vivo OriginOS, Honor MagicOS) ITGSA Fair-Memory trim cooperation
 * for the isolated `:vpn` background service process.
 */
class AxiomPowerMemoryGuard(
    private val context: Context,
    private val onEnterDozeSuspend: () -> Unit,
    private val onExitDozeResume: () -> Unit,
    private val onMemoryTrimRequested: (aggressive: Boolean) -> Unit
) {
    companion object {
        private const val TAG = "AxiomPowerMemGuard"
        private const val DOZE_SUSPEND_DELAY_MS = 3_000L
        private const val ACTION_ITGSA_TRIM = "itgsa.intent.action.TRIM"
        private const val ACTION_ITGSA_KILL = "itgsa.intent.action.KILL"
        private const val EXTRA_COMMON_BUNDLE = "common"
        private const val KEY_NOTIFY_TYPE = "notifyType"
        private const val KEY_NOTIFY_ID = "notifyId"
        private const val KEY_CALLBACK = "callback"
    }

    private val appContext: Context = context.applicationContext
    private val powerManager: PowerManager? =
        appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager

    @Volatile
    var isDozeSuspended: Boolean = false
        private set

    @Volatile
    private var installed: Boolean = false

    @Volatile
    private var dozeReceiverRegistered: Boolean = false

    @Volatile
    private var itgsaReceiverRegistered: Boolean = false

    private var guardThread: HandlerThread? = null
    private var guardHandler: Handler? = null

    private val dozeSuspendRunnable = Runnable {
        if (!installed) return@Runnable
        val pm = powerManager ?: return@Runnable
        if (!pm.isInteractive && isDeviceIdle(pm) && !isDozeSuspended) {
            isDozeSuspended = true
            Log.i(TAG, "Entered Doze deep-idle suspend state")
            runCatching { onEnterDozeSuspend() }
                .onFailure { Log.w(TAG, "onEnterDozeSuspend error: ${it.message}") }
        }
    }

    private val dozeReceiver = object : BroadcastReceiver() {
        override fun onReceive(receiverContext: Context?, intent: Intent?) {
            if (!installed) return
            val action = intent?.action ?: return
            val handler = guardHandler ?: return
            val pm = powerManager

            when (action) {
                Intent.ACTION_SCREEN_ON,
                Intent.ACTION_USER_PRESENT -> {
                    handler.removeCallbacks(dozeSuspendRunnable)
                    if (isDozeSuspended) {
                        isDozeSuspended = false
                        Log.i(TAG, "Exited Doze deep-idle suspend on $action")
                        runCatching { onExitDozeResume() }
                            .onFailure { Log.w(TAG, "onExitDozeResume error: ${it.message}") }
                    }
                }

                Intent.ACTION_SCREEN_OFF,
                PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED -> {
                    val interactive = pm?.isInteractive ?: true
                    val idle = pm != null && isDeviceIdle(pm)
                    if (!interactive && idle) {
                        if (!isDozeSuspended) {
                            handler.removeCallbacks(dozeSuspendRunnable)
                            handler.postDelayed(dozeSuspendRunnable, DOZE_SUSPEND_DELAY_MS)
                        }
                    } else {
                        handler.removeCallbacks(dozeSuspendRunnable)
                        if (isDozeSuspended) {
                            isDozeSuspended = false
                            Log.i(TAG, "Exited Doze deep-idle suspend (idle=$idle, interactive=$interactive)")
                            runCatching { onExitDozeResume() }
                                .onFailure { Log.w(TAG, "onExitDozeResume error: ${it.message}") }
                        }
                    }
                }
            }
        }
    }

    private val itgsaReceiver = object : BroadcastReceiver() {
        override fun onReceive(receiverContext: Context?, intent: Intent?) {
            if (!installed) return
            val action = intent?.action ?: return
            if (action != ACTION_ITGSA_TRIM && action != ACTION_ITGSA_KILL) return

            val aggressive = action.endsWith("KILL")
            runCatching { onMemoryTrimRequested(aggressive) }
                .onFailure { Log.w(TAG, "onMemoryTrimRequested error: ${it.message}") }

            val commonBundle = runCatching {
                intent.getBundleExtra(EXTRA_COMMON_BUNDLE)
                    ?: intent.extras?.getBundle(EXTRA_COMMON_BUNDLE)
            }.getOrNull() ?: return

            val notifyType = commonBundle.getInt(KEY_NOTIFY_TYPE, 0)
            val notifyId = commonBundle.getInt(KEY_NOTIFY_ID, 0)
            val callback = runCatching { commonBundle.getBinder(KEY_CALLBACK) }.getOrNull() ?: return

            val data = Parcel.obtain()
            val reply = Parcel.obtain()
            try {
                data.writeInt(notifyType)
                data.writeInt(notifyId)
                data.writeInt(0)
                data.writeBundle(Bundle())
                callback.transact(
                    IBinder.FIRST_CALL_TRANSACTION,
                    data,
                    reply,
                    IBinder.FLAG_ONEWAY
                )
            } catch (t: Throwable) {
                Log.d(TAG, "ITGSA binder callback transact skipped: ${t.message}")
            } finally {
                reply.recycle()
                data.recycle()
            }
        }
    }

    private fun isDeviceIdle(pm: PowerManager): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching { pm.isDeviceIdleMode }.getOrDefault(false)
        } else {
            false
        }
    }

    private fun registerExportedReceiverCompat(
        receiver: BroadcastReceiver,
        filter: IntentFilter,
        handler: Handler
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(
                receiver,
                filter,
                null,
                handler,
                Context.RECEIVER_EXPORTED
            )
        } else {
            appContext.registerReceiver(
                receiver,
                filter,
                null,
                handler
            )
        }
    }

    @Synchronized
    fun install() {
        if (installed) return
        installed = true
        isDozeSuspended = false

        val thread = HandlerThread("axiom-fair-mem").apply { start() }
        val handler = Handler(thread.looper)
        guardThread = thread
        guardHandler = handler

        runCatching {
            val dozeFilter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
                }
            }
            registerExportedReceiverCompat(dozeReceiver, dozeFilter, handler)
            dozeReceiverRegistered = true
        }.onFailure {
            Log.w(TAG, "Doze receiver registration failed: ${it.message}")
        }

        runCatching {
            val itgsaFilter = IntentFilter().apply {
                addAction(ACTION_ITGSA_TRIM)
                addAction(ACTION_ITGSA_KILL)
            }
            registerExportedReceiverCompat(itgsaReceiver, itgsaFilter, handler)
            itgsaReceiverRegistered = true
        }.onFailure {
            Log.d(TAG, "ITGSA receiver registration skipped: ${it.message}")
        }
    }

    @Synchronized
    fun uninstall() {
        if (!installed) return
        installed = false
        isDozeSuspended = false

        guardHandler?.removeCallbacksAndMessages(null)

        if (dozeReceiverRegistered) {
            dozeReceiverRegistered = false
            runCatching { appContext.unregisterReceiver(dozeReceiver) }
        }
        if (itgsaReceiverRegistered) {
            itgsaReceiverRegistered = false
            runCatching { appContext.unregisterReceiver(itgsaReceiver) }
        }

        val thread = guardThread
        guardHandler = null
        guardThread = null
        runCatching { thread?.quitSafely() }
    }
}
