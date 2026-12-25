package app.koma.reader

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Pure JVM-testable schedule math for Koma's periodic background library
 * update trigger.
 */
object BackgroundUpdateScheduleConfig {
    const val JOB_ID: Int = 4401
    const val MIN_FLEX_MS: Long = 15L * 60L * 1000L
    const val MAX_FLEX_MS: Long = 2L * 60L * 60L * 1000L
    const val PREFS_NAME: String = "koma_bg_updates"
    const val KEY_PENDING_TRIGGER_MS: String = "pending_trigger_ms"
    const val KEY_LAST_TRIGGER_MS: String = "last_trigger_ms"

    /**
     * Maps Dart's [AutoUpdateInterval.name] to a periodic JobScheduler interval
     * in milliseconds, or `null` when background scheduling should be cancelled
     * (`never` / `onLaunch` / unknown).
     */
    fun resolveIntervalMillis(intervalName: String?): Long? = when (intervalName) {
        "every6Hours" -> 6L * 60L * 60L * 1000L
        "every12Hours" -> 12L * 60L * 60L * 1000L
        "daily" -> 24L * 60L * 60L * 1000L
        "every2Days" -> 48L * 60L * 60L * 1000L
        else -> null
    }

    /**
     * Flex window for Android N+ `setPeriodic(intervalMillis, flexMillis)`:
     * 1/6th of the interval, clamped between 15 minutes and 2 hours so Android
     * can batch wakeups cleanly without drifting far from the user's cadence.
     */
    fun resolveFlexMillis(intervalMillis: Long): Long =
        (intervalMillis / 6L).coerceIn(MIN_FLEX_MS, MAX_FLEX_MS)
}

/**
 * Manages the Android [JobScheduler] periodic trigger for library updates.
 *
 * Intentionally a thin trigger: Koma's chapter sweep depends on main-isolate
 * stores and `UpdateSweepCursor` rotation, so when the OS wakes the job we
 * persist a pending-trigger timestamp and immediately nudge the live Flutter
 * channel if attached (or let the next launch/resume drain the trigger and
 * run a resumable sweep).
 */
object BackgroundUpdateScheduler {
    private const val TAG = "KomaBgUpdates"

    @Volatile
    var activeChannel: MethodChannel? = null

    fun schedule(
        context: Context,
        intervalName: String?,
        wifiOnly: Boolean,
        chargingOnly: Boolean,
    ): Boolean {
        val intervalMs = BackgroundUpdateScheduleConfig.resolveIntervalMillis(intervalName)
        if (intervalMs == null) {
            cancel(context)
            return false
        }
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return false

        val component = ComponentName(context, BackgroundUpdateJobService::class.java)

        fun buildJob(persisted: Boolean): JobInfo {
            val builder = JobInfo.Builder(BackgroundUpdateScheduleConfig.JOB_ID, component)
                .setRequiresCharging(chargingOnly)
                .setPersisted(persisted)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setRequiresBatteryNotLow(true)
            }
            if (wifiOnly && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                // Exclude VPN relays when Wi-Fi-only is enabled so a metered VPN
                // tunnel cannot defeat the unmetered-network constraint.
                val request = NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                    .build()
                builder.setRequiredNetwork(request)
            } else {
                val networkType = if (wifiOnly) {
                    JobInfo.NETWORK_TYPE_UNMETERED
                } else {
                    JobInfo.NETWORK_TYPE_ANY
                }
                builder.setRequiredNetworkType(networkType)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                builder.setPeriodic(
                    intervalMs,
                    BackgroundUpdateScheduleConfig.resolveFlexMillis(intervalMs),
                )
            } else {
                builder.setPeriodic(intervalMs)
            }
            return builder.build()
        }

        return try {
            val result = try {
                scheduler.schedule(buildJob(persisted = true))
            } catch (_: SecurityException) {
                // Fallback if RECEIVE_BOOT_COMPLETED is restricted on a ROM.
                scheduler.schedule(buildJob(persisted = false))
            }
            result == JobScheduler.RESULT_SUCCESS
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to schedule background library updates", t)
            false
        }
    }

    fun cancel(context: Context) {
        try {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            scheduler?.cancel(BackgroundUpdateScheduleConfig.JOB_ID)
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to cancel background library updates", t)
        }
    }

    fun recordPendingTrigger(context: Context, nowMs: Long = System.currentTimeMillis()) {
        try {
            val prefs = context.getSharedPreferences(
                BackgroundUpdateScheduleConfig.PREFS_NAME,
                Context.MODE_PRIVATE,
            )
            prefs.edit()
                .putLong(BackgroundUpdateScheduleConfig.KEY_PENDING_TRIGGER_MS, nowMs)
                .putLong(BackgroundUpdateScheduleConfig.KEY_LAST_TRIGGER_MS, nowMs)
                .apply()
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to persist pending background update trigger", t)
        }
    }

    fun consumePendingTrigger(context: Context): Long? {
        return try {
            val prefs = context.getSharedPreferences(
                BackgroundUpdateScheduleConfig.PREFS_NAME,
                Context.MODE_PRIVATE,
            )
            if (!prefs.contains(BackgroundUpdateScheduleConfig.KEY_PENDING_TRIGGER_MS)) {
                return null
            }
            val value = prefs.getLong(BackgroundUpdateScheduleConfig.KEY_PENDING_TRIGGER_MS, -1L)
            prefs.edit()
                .remove(BackgroundUpdateScheduleConfig.KEY_PENDING_TRIGGER_MS)
                .apply()
            if (value > 0L) value else null
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to consume pending background update trigger", t)
            null
        }
    }
}

class BackgroundUpdateJobService : JobService() {
    private var jobScope: CoroutineScope? = null
    private var activeJob: Job? = null
    @Volatile
    private var stoppedBySystem = false

    override fun onStartJob(params: JobParameters?): Boolean {
        val nowMs = System.currentTimeMillis()
        BackgroundUpdateScheduler.recordPendingTrigger(applicationContext, nowMs)

        stoppedBySystem = false
        activeJob?.cancel()
        jobScope?.cancel()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        jobScope = scope
        activeJob = scope.launch {
            try {
                HeadlessLibraryUpdateRunner(applicationContext).runSweep()
                val channel = BackgroundUpdateScheduler.activeChannel
                if (channel != null) {
                    Handler(Looper.getMainLooper()).post {
                        try {
                            BackgroundUpdateScheduler.activeChannel?.invokeMethod(
                                "onBackgroundUpdateTick",
                                System.currentTimeMillis(),
                            )
                        } catch (_: Throwable) {
                            // Pending flag stays persisted so next resume catches it.
                        }
                    }
                }
            } catch (_: CancellationException) {
                // Job preempted by Android; onStopJob requests reschedule.
            } catch (t: Throwable) {
                Log.w("KomaBgUpdates", "Headless background update sweep failed", t)
            } finally {
                if (!stoppedBySystem) {
                    jobFinished(params, false)
                }
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        stoppedBySystem = true
        activeJob?.cancel()
        activeJob = null
        jobScope?.cancel()
        jobScope = null
        LibraryUpdateNotifier.cancelUpdateProgress(applicationContext)
        return true
    }
}
