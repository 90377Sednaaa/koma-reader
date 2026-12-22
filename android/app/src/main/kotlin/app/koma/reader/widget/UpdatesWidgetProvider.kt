package app.koma.reader.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import app.koma.reader.LibraryUpdateNotifier
import app.koma.reader.MainActivity
import app.koma.reader.R

class UpdatesWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = context.getSharedPreferences(
            ContinueReadingWidgetProvider.WIDGET_PREFS,
            Context.MODE_PRIVATE,
        )
        val appLocked = context.getSharedPreferences(
            ContinueReadingWidgetProvider.APP_LOCK_PREFS,
            Context.MODE_PRIVATE,
        ).getBoolean(ContinueReadingWidgetProvider.KEY_APP_LOCK_ENABLED, false)
        val entries = WidgetPayloadCodec.decode(
            prefs.getString(ContinueReadingWidgetProvider.KEY_UPDATE_ITEMS, null),
        )

        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_koma_list)
            views.setTextViewText(R.id.widget_title, "Unread Updates")
            if (WidgetPayloadCodec.shouldMaskForAppLock(appLocked)) {
                views.setTextViewText(R.id.widget_body, "Unlock Koma to view your updates")
            } else if (entries.isEmpty()) {
                views.setTextViewText(R.id.widget_body, "All caught up")
            } else {
                val text = entries.take(5).joinToString("\n") {
                    if (it.subtitle.isNotBlank()) "${it.title} • ${it.subtitle}" else it.title
                }
                views.setTextViewText(R.id.widget_body, text)
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(LibraryUpdateNotifier.EXTRA_OPEN_ROUTE, LibraryUpdateNotifier.ROUTE_UPDATES)
                data = Uri.parse(
                    WidgetPayloadCodec.buildTileDeepLinkUri(
                        "updates",
                        entries.firstOrNull()?.key ?: "all",
                    ),
                )
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            views.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(context, widgetId + 10000, launchIntent, pendingFlags),
            )
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
