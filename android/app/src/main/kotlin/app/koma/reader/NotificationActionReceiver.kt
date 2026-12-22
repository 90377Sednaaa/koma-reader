package app.koma.reader

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat

/**
 * Handles quick actions ("Mark read", "Download") from per-manga grouped
 * update child notifications. Persists pending actions into SharedPreferences
 * when Flutter is not running so the next launch can drain them cleanly.
 */
class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val bookmarkKey = intent.getStringExtra(EXTRA_BOOKMARK_KEY) ?: return
        val notifId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, -1)

        if (notifId > 0) {
            try {
                NotificationManagerCompat.from(context).cancel(notifId)
            } catch (_: Throwable) {}
        }

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val queueKey = when (action) {
            ACTION_MARK_READ -> KEY_PENDING_MARK_READ
            ACTION_DOWNLOAD -> KEY_PENDING_DOWNLOAD
            else -> return
        }
        val existing = prefs.getStringSet(queueKey, emptySet())?.toMutableSet() ?: mutableSetOf()
        existing.add(bookmarkKey)
        prefs.edit().putStringSet(queueKey, existing).apply()
    }

    companion object {
        const val ACTION_MARK_READ = "app.koma.reader.ACTION_MARK_READ"
        const val ACTION_DOWNLOAD = "app.koma.reader.ACTION_DOWNLOAD"
        const val EXTRA_BOOKMARK_KEY = "bookmark_key"
        const val EXTRA_NOTIFICATION_ID = "notification_id"
        const val PREFS_NAME = "koma_notif_actions"
        const val KEY_PENDING_MARK_READ = "pending_mark_read"
        const val KEY_PENDING_DOWNLOAD = "pending_download"
    }
}
