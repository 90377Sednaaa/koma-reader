package app.koma.reader

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * Pure JVM-testable formatting logic for Koma's grouped library update
 * notifications.
 */
object LibraryUpdateNotificationFormatter {
    const val MAX_TITLE_LEN: Int = 45
    const val MAX_EXPANDED_LINES: Int = 10

    fun chopTitle(raw: String, maxLen: Int = MAX_TITLE_LEN): String {
        val clean = raw.trim().replace(Regex("\\s+"), " ")
        if (clean.length <= maxLen) return clean
        return clean.take((maxLen - 1).coerceAtLeast(1)).trimEnd() + "\u2026"
    }

    fun formatContentText(
        titles: List<String>,
        totalNewChapters: Int,
        hideContent: Boolean,
    ): String {
        val titleCount = titles.size
        val chapterWord = if (totalNewChapters == 1) "chapter" else "chapters"
        val titleWord = if (titleCount == 1) "title" else "titles"
        if (hideContent || titleCount == 0) {
            return "$totalNewChapters new $chapterWord across $titleCount $titleWord"
        }
        if (titleCount == 1) {
            val suffix = if (totalNewChapters == 1) "1 new chapter" else "$totalNewChapters new chapters"
            return "${chopTitle(titles.first())} \u2022 $suffix"
        }
        return "$totalNewChapters new $chapterWord across $titleCount $titleWord"
    }

    fun formatExpandedLines(
        titles: List<String>,
        hideContent: Boolean,
    ): String? {
        if (hideContent || titles.size <= 1) return null
        val visible = titles.take(MAX_EXPANDED_LINES).map { chopTitle(it) }
        val remaining = titles.size - visible.size
        return if (remaining > 0) {
            (visible + "+$remaining more").joinToString("\n")
        } else {
            visible.joinToString("\n")
        }
    }
}

/**
 * Posts grouped Android OS notifications when library update sweeps discover
 * new chapters, using Koma's monochrome [R.drawable.ic_stat_koma] icon.
 *
 * Uses `setGroupSummary(true)` + `GROUP_ALERT_SUMMARY` so N updated titles
 * produce a single calm alert rather than notification spam, respects
 * `hideContent` for lock-screen privacy, and routes taps directly into
 * Koma's Updates screen via [EXTRA_OPEN_ROUTE].
 */
object LibraryUpdateNotifier {
    private const val TAG = "KomaUpdateNotifier"
    const val CHANNEL_ID = "koma_library_updates"
    const val GROUP_KEY = "app.koma.reader.NEW_CHAPTERS"
    const val SUMMARY_NOTIFICATION_ID = 4402
    const val EXTRA_OPEN_ROUTE = "koma_open_route"
    const val ROUTE_UPDATES = "updates"

    fun showNewChapters(
        context: Context,
        titles: List<String>,
        totalNewChapters: Int,
        hideContent: Boolean,
    ): Boolean {
        if (titles.isEmpty() || totalNewChapters <= 0) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        return try {
            ensureChannel(context)
            val contentText = LibraryUpdateNotificationFormatter.formatContentText(
                titles = titles,
                totalNewChapters = totalNewChapters,
                hideContent = hideContent,
            )
            val expandedText = LibraryUpdateNotificationFormatter.formatExpandedLines(
                titles = titles,
                hideContent = hideContent,
            )

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_ROUTE, ROUTE_UPDATES)
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_IMMUTABLE
                } else {
                    0
                }
            val tapIntent = PendingIntent.getActivity(
                context,
                SUMMARY_NOTIFICATION_ID,
                launchIntent,
                pendingFlags,
            )

            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_koma)
                .setContentTitle("New chapters available")
                .setContentText(contentText)
                .setContentIntent(tapIntent)
                .setAutoCancel(true)
                .setGroup(GROUP_KEY)
                .setGroupSummary(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(
                    if (hideContent) {
                        NotificationCompat.VISIBILITY_PRIVATE
                    } else {
                        NotificationCompat.VISIBILITY_PUBLIC
                    },
                )

            if (expandedText != null) {
                builder.setStyle(NotificationCompat.BigTextStyle().bigText(expandedText))
            }

            NotificationManagerCompat.from(context)
                .notify(SUMMARY_NOTIFICATION_ID, builder.build())
            true
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to post library update notification", t)
            false
        }
    }

    fun cancel(context: Context) {
        try {
            NotificationManagerCompat.from(context).cancel(SUMMARY_NOTIFICATION_ID)
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to cancel library update notification", t)
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Library Updates",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Notifications when newly published manga chapters are found"
        }
        manager.createNotificationChannel(channel)
    }
}
