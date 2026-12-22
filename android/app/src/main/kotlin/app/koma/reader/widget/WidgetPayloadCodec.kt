package app.koma.reader.widget

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

data class WidgetEntry(
    val key: String,
    val title: String,
    val subtitle: String,
)

/**
 * Pure JVM-testable codec and deep-link URI builder for Koma's Android
 * home-screen widgets. Uses unique `koma://widget/$route/$encodedKey` URIs per
 * row to avoid Android PendingIntent deduplication (Issue 238793260).
 */
object WidgetPayloadCodec {
    private val json = Json { ignoreUnknownKeys = true }

    fun encode(entries: List<WidgetEntry>): String = buildJsonArray {
        for (entry in entries) {
            add(
                buildJsonObject {
                    put("key", JsonPrimitive(entry.key))
                    put("title", JsonPrimitive(entry.title))
                    put("subtitle", JsonPrimitive(entry.subtitle))
                },
            )
        }
    }.toString()

    fun decode(raw: String?): List<WidgetEntry> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val array = json.parseToJsonElement(raw) as? JsonArray ?: return emptyList()
            array.mapNotNull { elem ->
                val obj = elem as? JsonObject ?: return@mapNotNull null
                WidgetEntry(
                    key = obj["key"]?.jsonPrimitive?.contentOrNull ?: "",
                    title = obj["title"]?.jsonPrimitive?.contentOrNull ?: "",
                    subtitle = obj["subtitle"]?.jsonPrimitive?.contentOrNull ?: "",
                )
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun buildTileDeepLinkUri(route: String, key: String): String {
        val safeRoute = route.trim().ifEmpty { "open" }
        val safeKey = key.trim().replace(Regex("[^A-Za-z0-9._-]"), "_")
        return "koma://widget/$safeRoute/$safeKey"
    }

    fun shouldMaskForAppLock(appLocked: Boolean): Boolean = appLocked
}
