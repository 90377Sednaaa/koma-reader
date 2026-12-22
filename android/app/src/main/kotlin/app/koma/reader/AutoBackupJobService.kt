package app.koma.reader

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/**
 * Pure JVM-testable schedule math for Koma's periodic local auto-backup job.
 */
object AutoBackupScheduleConfig {
    const val JOB_ID: Int = 4404
    const val MIN_INTERVAL_MS: Long = 6L * 60L * 60L * 1000L
    const val MAX_INTERVAL_MS: Long = 30L * 24L * 60L * 60L * 1000L
    const val MIN_FLEX_MS: Long = 15L * 60L * 1000L
    const val MAX_FLEX_MS: Long = 2L * 60L * 60L * 1000L
    const val PREFS_NAME: String = "koma_auto_backup"
    const val KEY_PENDING_TRIGGER_MS: String = "pending_trigger_ms"

    fun resolveIntervalMillis(intervalHours: Int): Long? {
        if (intervalHours <= 0) return null
        val ms = intervalHours.toLong() * 60L * 60L * 1000L
        return ms.coerceIn(MIN_INTERVAL_MS, MAX_INTERVAL_MS)
    }

    fun resolveFlexMillis(intervalMillis: Long): Long =
        (intervalMillis / 6L).coerceIn(MIN_FLEX_MS, MAX_FLEX_MS)
}

object AutoBackupScheduler {
    private const val TAG = "KomaAutoBackup"

    @Volatile
    var activeChannel: MethodChannel? = null

    fun schedule(context: Context, intervalHours: Int): Boolean {
        val intervalMs = AutoBackupScheduleConfig.resolveIntervalMillis(intervalHours)
        if (intervalMs == null) {
            cancel(context)
            return false
        }
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return false
        val component = ComponentName(context, AutoBackupJobService::class.java)

        fun buildJob(persisted: Boolean): JobInfo {
            val builder = JobInfo.Builder(AutoBackupScheduleConfig.JOB_ID, component)
                .setPersisted(persisted)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setRequiresBatteryNotLow(true)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                builder.setPeriodic(
                    intervalMs,
                    AutoBackupScheduleConfig.resolveFlexMillis(intervalMs),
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
                scheduler.schedule(buildJob(persisted = false))
            }
            result == JobScheduler.RESULT_SUCCESS
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to schedule periodic auto-backup", t)
            false
        }
    }

    fun cancel(context: Context) {
        try {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            scheduler?.cancel(AutoBackupScheduleConfig.JOB_ID)
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to cancel periodic auto-backup", t)
        }
    }

    fun recordPendingTrigger(context: Context, nowMs: Long = System.currentTimeMillis()) {
        try {
            context.getSharedPreferences(AutoBackupScheduleConfig.PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putLong(AutoBackupScheduleConfig.KEY_PENDING_TRIGGER_MS, nowMs)
                .apply()
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to record pending auto-backup trigger", t)
        }
    }

    fun consumePendingTrigger(context: Context): Long? {
        return try {
            val prefs = context.getSharedPreferences(
                AutoBackupScheduleConfig.PREFS_NAME,
                Context.MODE_PRIVATE,
            )
            if (!prefs.contains(AutoBackupScheduleConfig.KEY_PENDING_TRIGGER_MS)) {
                return null
            }
            val value = prefs.getLong(AutoBackupScheduleConfig.KEY_PENDING_TRIGGER_MS, -1L)
            prefs.edit().remove(AutoBackupScheduleConfig.KEY_PENDING_TRIGGER_MS).apply()
            if (value > 0L) value else null
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to consume pending auto-backup trigger", t)
            null
        }
    }
}

class AutoBackupJobService : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        val nowMs = System.currentTimeMillis()
        AutoBackupScheduler.recordPendingTrigger(applicationContext, nowMs)
        val channel = AutoBackupScheduler.activeChannel
        if (channel != null) {
            Handler(Looper.getMainLooper()).post {
                try {
                    AutoBackupScheduler.activeChannel?.invokeMethod("onAutoBackupTick", nowMs)
                } catch (_: Throwable) {}
            }
        }
        jobFinished(params, false)
        return false
    }

    override fun onStopJob(params: JobParameters?): Boolean = false
}
