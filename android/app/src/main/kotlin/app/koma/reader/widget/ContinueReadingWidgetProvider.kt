package app.koma.reader.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import app.koma.reader.MainActivity
import app.koma.reader.R

class ContinueReadingWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
        val appLocked = context.getSharedPreferences(APP_LOCK_PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_APP_LOCK_ENABLED, false)
        val entries = WidgetPayloadCodec.decode(prefs.getString(KEY_CONTINUE_ITEMS, null))

        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_koma_list)
            views.setTextViewText(R.id.widget_title, "Continue Reading")
            if (WidgetPayloadCodec.shouldMaskForAppLock(appLocked)) {
                views.setTextViewText(R.id.widget_body, "Unlock Koma to view your library")
            } else if (entries.isEmpty()) {
                views.setTextViewText(R.id.widget_body, "No series in progress yet")
            } else {
                val text = entries.take(5).joinToString("\n") {
                    if (it.subtitle.isNotBlank()) "${it.title} • ${it.subtitle}" else it.title
                }
                views.setTextViewText(R.id.widget_body, text)
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                data = Uri.parse(
                    WidgetPayloadCodec.buildTileDeepLinkUri(
                        "continue",
                        entries.firstOrNull()?.key ?: "home",
                    ),
                )
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            views.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(context, widgetId, launchIntent, pendingFlags),
            )
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    companion object {
        const val WIDGET_PREFS = "koma_widget_prefs"
        const val APP_LOCK_PREFS = "koma_app_lock_prefs"
        const val KEY_APP_LOCK_ENABLED = "app_lock_enabled"
        const val KEY_CONTINUE_ITEMS = "continue_items_json"
        const val KEY_UPDATE_ITEMS = "update_items_json"
    }
}
