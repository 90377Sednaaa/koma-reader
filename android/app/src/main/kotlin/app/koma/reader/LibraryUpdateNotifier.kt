package app.koma.reader

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.io.File
import kotlin.math.absoluteValue

data class UpdateNotifItem(
    val bookmarkKey: String,
    val title: String,
    val latestLabel: String,
    val newCount: Int,
    val coverPath: String? = null,
)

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

    fun formatExtensionContentText(names: List<String>): String {
        if (names.isEmpty()) return "Extension updates are ready to install"
        if (names.size == 1) {
            return "${chopTitle(names.first())} has an update"
        }
        return "${names.size} extensions can be updated"
    }

    fun formatExtensionExpandedLines(names: List<String>): String? {
        if (names.size <= 1) return null
        val visible = names.take(MAX_EXPANDED_LINES).map { chopTitle(it) }
        val remaining = names.size - visible.size
        return if (remaining > 0) {
            (visible + "+$remaining more").joinToString("\n")
        } else {
            visible.joinToString("\n")
        }
    }

    /** Deterministic non-colliding notification ID for a per-manga child alert. */
    fun childNotificationId(bookmarkKey: String): Int =
        10000 + (bookmarkKey.hashCode().absoluteValue % 50000)

    fun formatProgressText(current: Int, total: Int, currentTitle: String): String {
        val base = if (total > 0) "$current / $total" else "$current"
        return if (currentTitle.isBlank()) base else "$base • ${chopTitle(currentTitle, 32)}"
    }

    fun formatErrorSummary(errorCount: Int): String =
        if (errorCount == 1) "1 title failed to update" else "$errorCount titles failed to update"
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
    const val PROGRESS_CHANNEL_ID = "koma_update_progress"
    const val ERROR_CHANNEL_ID = "koma_update_errors"
    const val EXTENSION_CHANNEL_ID = "koma_extension_updates"
    const val GROUP_KEY = "app.koma.reader.NEW_CHAPTERS"
    const val SUMMARY_NOTIFICATION_ID = 4402
    const val EXTENSION_NOTIFICATION_ID = 4403
    const val PROGRESS_NOTIFICATION_ID = 4405
    const val ERROR_NOTIFICATION_ID = 4406
    const val EXTRA_OPEN_ROUTE = "koma_open_route"
    const val EXTRA_OPEN_BOOKMARK_KEY = "koma_open_bookmark_key"
    const val ROUTE_UPDATES = "updates"
    const val ROUTE_EXTENSIONS = "extensions"
    const val MAX_CHILD_NOTIFICATIONS = 6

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

    fun showNewChaptersDetailed(
        context: Context,
        items: List<UpdateNotifItem>,
        totalNewChapters: Int,
        hideContent: Boolean,
    ): Boolean {
        val posted = showNewChapters(
            context = context,
            titles = items.map { it.title },
            totalNewChapters = totalNewChapters,
            hideContent = hideContent,
        )
        if (!posted || hideContent) return posted
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        for (item in items.take(MAX_CHILD_NOTIFICATIONS)) {
            if (item.bookmarkKey.isBlank()) continue
            val childId = LibraryUpdateNotificationFormatter.childNotificationId(item.bookmarkKey)
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_ROUTE, ROUTE_UPDATES)
                putExtra(EXTRA_OPEN_BOOKMARK_KEY, item.bookmarkKey)
            }
            val openPending = PendingIntent.getActivity(context, childId, openIntent, pendingFlags)
            val markReadIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_MARK_READ
                putExtra(NotificationActionReceiver.EXTRA_BOOKMARK_KEY, item.bookmarkKey)
                putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, childId)
            }
            val markReadPending =
                PendingIntent.getBroadcast(context, childId + 1, markReadIntent, pendingFlags)
            val downloadIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_DOWNLOAD
                putExtra(NotificationActionReceiver.EXTRA_BOOKMARK_KEY, item.bookmarkKey)
                putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, childId)
            }
            val downloadPending =
                PendingIntent.getBroadcast(context, childId + 2, downloadIntent, pendingFlags)
            val subtitle = if (item.latestLabel.isNotBlank()) {
                "${item.latestLabel} • ${item.newCount} new"
            } else {
                if (item.newCount == 1) "1 new chapter" else "${item.newCount} new chapters"
            }
            val child = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_koma)
                .setContentTitle(LibraryUpdateNotificationFormatter.chopTitle(item.title))
                .setContentText(subtitle)
                .setContentIntent(openPending)
                .setAutoCancel(true)
                .setGroup(GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                .addAction(0, "Open", openPending)
                .addAction(0, "Mark read", markReadPending)
                .addAction(0, "Download", downloadPending)
            decodeCoverBitmap(item.coverPath)?.let { bmp ->
                child.setLargeIcon(bmp)
                child.setStyle(
                    NotificationCompat.BigPictureStyle()
                        .bigPicture(bmp)
                        .bigLargeIcon(null as Bitmap?),
                )
            }
            try {
                NotificationManagerCompat.from(context).notify(childId, child.build())
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to post child update notification", t)
            }
        }
        return true
    }

    fun showUpdateProgress(
        context: Context,
        current: Int,
        total: Int,
        currentTitle: String,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        ensureProgressChannel(context)
        val text = LibraryUpdateNotificationFormatter.formatProgressText(current, total, currentTitle)
        val builder = NotificationCompat.Builder(context, PROGRESS_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_koma)
            .setContentTitle("Updating library")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(total.coerceAtLeast(1), current.coerceAtLeast(0), total <= 0)
        try {
            NotificationManagerCompat.from(context).notify(PROGRESS_NOTIFICATION_ID, builder.build())
        } catch (_: Throwable) {}
    }

    fun cancelUpdateProgress(context: Context) {
        try {
            NotificationManagerCompat.from(context).cancel(PROGRESS_NOTIFICATION_ID)
        } catch (_: Throwable) {}
    }

    fun showUpdateErrors(context: Context, errorCount: Int): Boolean {
        if (errorCount <= 0) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return false
        ensureErrorChannel(context)
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_ROUTE, ROUTE_UPDATES)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val tapIntent = PendingIntent.getActivity(context, ERROR_NOTIFICATION_ID, launchIntent, pendingFlags)
        val builder = NotificationCompat.Builder(context, ERROR_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_koma)
            .setContentTitle("Library update errors")
            .setContentText(LibraryUpdateNotificationFormatter.formatErrorSummary(errorCount))
            .setContentIntent(tapIntent)
            .setAutoCancel(true)
        return try {
            NotificationManagerCompat.from(context).notify(ERROR_NOTIFICATION_ID, builder.build())
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun decodeCoverBitmap(path: String?): Bitmap? {
        if (path.isNullOrBlank()) return null
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile) return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            var sample = 1
            while (bounds.outWidth / sample > 512 || bounds.outHeight / sample > 512) {
                sample *= 2
            }
            BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = sample },
            )
        } catch (_: Throwable) {
            null
        }
    }

    fun cancel(context: Context) {
        try {
            val compat = NotificationManagerCompat.from(context)
            compat.cancel(SUMMARY_NOTIFICATION_ID)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val sysManager =
                    context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                sysManager?.activeNotifications?.forEach { active ->
                    if (active.notification?.group == GROUP_KEY) {
                        compat.cancel(active.id)
                    }
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to cancel library update notification", t)
        }
    }

    fun showExtensionUpdates(
        context: Context,
        names: List<String>,
    ): Boolean {
        if (names.isEmpty()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        return try {
            ensureExtensionChannel(context)
            val contentText =
                LibraryUpdateNotificationFormatter.formatExtensionContentText(names)
            val expandedText =
                LibraryUpdateNotificationFormatter.formatExtensionExpandedLines(names)

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_OPEN_ROUTE, ROUTE_EXTENSIONS)
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_IMMUTABLE
                } else {
                    0
                }
            val tapIntent = PendingIntent.getActivity(
                context,
                EXTENSION_NOTIFICATION_ID,
                launchIntent,
                pendingFlags,
            )

            val builder = NotificationCompat.Builder(context, EXTENSION_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_koma)
                .setContentTitle("Extension updates available")
                .setContentText(contentText)
                .setContentIntent(tapIntent)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)

            if (expandedText != null) {
                builder.setStyle(NotificationCompat.BigTextStyle().bigText(expandedText))
            }

            NotificationManagerCompat.from(context)
                .notify(EXTENSION_NOTIFICATION_ID, builder.build())
            true
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to post extension update notification", t)
            false
        }
    }

    fun cancelExtensionUpdates(context: Context) {
        try {
            NotificationManagerCompat.from(context).cancel(EXTENSION_NOTIFICATION_ID)
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to cancel extension update notification", t)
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

    private fun ensureProgressChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
        if (manager.getNotificationChannel(PROGRESS_CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                PROGRESS_CHANNEL_ID,
                "Update Progress",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Ongoing progress while checking followed titles"
            },
        )
    }

    private fun ensureErrorChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
        if (manager.getNotificationChannel(ERROR_CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                ERROR_CHANNEL_ID,
                "Update Errors",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Alerts when followed titles fail to check for updates"
            },
        )
    }

    private fun ensureExtensionChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
        if (manager.getNotificationChannel(EXTENSION_CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            EXTENSION_CHANNEL_ID,
            "Extension Updates",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Notifications when installed extensions have updates available"
        }
        manager.createNotificationChannel(channel)
    }
}
