package app.koma.reader

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.time.Instant
import java.time.OffsetDateTime
import java.util.Base64

data class BgBookmarkRow(
    val key: String,
    val title: String,
    val coverUrl: String,
    val sourceId: String,
    val sourceKey: String,
    val status: String,
    val categories: List<String>,
    val chapterCount: Int,
    val completedCount: Int,
    val lastChapterId: String,
    val lastChapterIndex: Int,
    val updateStrategy: Int,
    val malId: Int,
    val updatedAtMs: Long,
)

data class BgUpdateConfig(
    val includedStatuses: Set<String>,
    val excludedCategories: Set<String>,
    val mutedKeys: Set<String>,
    val skipWithUnread: Boolean,
    val skipNotStarted: Boolean,
    val useReleaseCadence: Boolean,
    val nextDueMsByKey: Map<String, Long>,
    val notifyOnNewChapters: Boolean,
    val hideNotificationContent: Boolean,
)

data class BgFetchedChapter(
    val id: String,
    val name: String,
    val number: Float,
    val dateUploadMs: Long,
)

data class BgDeltaResult(
    val newCount: Int,
    val latestLabel: String,
    val latestIndex: Int,
    val shouldPersistBaseline: Boolean,
    val baselineToPersist: Int?,
)

/**
 * Pure JVM-testable eligibility, chapter-ordering, baseline-delta, and
 * preference-decoding rules for native headless library update sweeps.
 */
object BackgroundUpdatePlanner {
    private const val FLUTTER_LIST_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu"
    private const val FLUTTER_JSON_LIST_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"

    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    fun parseMihonSourceId(sourceId: String): Long? {
        if (!sourceId.startsWith("mihon_")) return null
        return sourceId.removePrefix("mihon_").toLongOrNull()?.takeIf { it > 0L }
    }

    /** Exact parity with Dart's `UpdateEligibleStatus.fromBookmarkStatus`. */
    fun normalizeStatus(raw: String): String = when (raw.trim().lowercase()) {
        "reading" -> "reading"
        "plantoread", "plan_to_read" -> "planToRead"
        "onhold", "on_hold" -> "onHold"
        "completed" -> "completed"
        "dropped" -> "dropped"
        else -> "unset"
    }

    fun isEligible(
        row: BgBookmarkRow,
        config: BgUpdateConfig,
        nowMs: Long,
    ): Boolean {
        if (parseMihonSourceId(row.sourceId) == null) return false
        if (row.sourceKey.isBlank()) return false
        if (row.key in config.mutedKeys) return false
        // UpdateStrategy.ONLY_FETCH_ONCE == 1
        if (row.updateStrategy == 1 && row.chapterCount > 0) return false
        if (normalizeStatus(row.status) !in config.includedStatuses) return false
        if (row.categories.any { it in config.excludedCategories }) return false
        if (config.skipNotStarted) {
            val started = row.lastChapterId.isNotEmpty() ||
                row.lastChapterIndex > 0 ||
                row.completedCount > 0
            if (!started) return false
        }
        if (config.skipWithUnread && row.chapterCount > 0 && row.completedCount < row.chapterCount) {
            return false
        }
        if (config.useReleaseCadence) {
            val nextDue = config.nextDueMsByKey[row.key] ?: 0L
            if (nextDue > nowMs) return false
        }
        return true
    }

    /**
     * Normalizes chapter lists to ascending order (oldest first, newest last)
     * to match Dart's index-based update delta calculation.
     */
    fun orderChaptersAscending(chapters: List<BgFetchedChapter>): List<BgFetchedChapter> {
        if (chapters.size < 2) return chapters
        val firstNum = chapters.firstOrNull { it.number >= 0f }?.number
        val lastNum = chapters.lastOrNull { it.number >= 0f }?.number
        if (firstNum != null && lastNum != null && firstNum > lastNum) {
            return chapters.reversed()
        }
        return chapters
    }

    fun computeDelta(
        fetchedAsc: List<BgFetchedChapter>,
        knownBaselineIndex: Int?,
    ): BgDeltaResult? {
        if (fetchedAsc.isEmpty()) return null
        val latestIndex = fetchedAsc.size - 1
        val latestLabel = fetchedAsc.last().name.trim().ifEmpty { "Chapter ${latestIndex + 1}" }
        return if (knownBaselineIndex == null) {
            // First sight records baseline silently so existing backlog never spams alerts.
            BgDeltaResult(
                newCount = 0,
                latestLabel = latestLabel,
                latestIndex = latestIndex,
                shouldPersistBaseline = true,
                baselineToPersist = latestIndex,
            )
        } else {
            BgDeltaResult(
                newCount = (latestIndex - knownBaselineIndex).coerceAtLeast(0),
                latestLabel = latestLabel,
                latestIndex = latestIndex,
                shouldPersistBaseline = false,
                baselineToPersist = null,
            )
        }
    }

    fun parseBookmarkPayload(
        key: String,
        payloadJson: String,
        updatedAtMs: Long,
    ): BgBookmarkRow? {
        if (key.isBlank() || payloadJson.isBlank()) return null
        return try {
            val obj = json.parseToJsonElement(payloadJson).jsonObject
            val completedIds = obj["completedChapterIds"] as? JsonArray
            val categoriesArr = obj["categories"] as? JsonArray
            val categories = categoriesArr
                ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.takeIf(String::isNotBlank) }
                ?: emptyList()
            BgBookmarkRow(
                key = key,
                title = obj.str("title"),
                coverUrl = obj.str("coverUrl"),
                sourceId = obj.str("sourceId"),
                sourceKey = obj.str("sourceKey"),
                status = obj.str("status"),
                categories = categories,
                chapterCount = obj.int("chapterCount"),
                completedCount = completedIds?.size ?: 0,
                lastChapterId = obj.str("lastChapterId"),
                lastChapterIndex = obj.int("lastChapterIndex"),
                updateStrategy = obj.int("updateStrategy"),
                malId = obj.int("malId"),
                updatedAtMs = updatedAtMs,
            )
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * Decodes a Flutter `shared_preferences` string list stored either as a
     * native Android `Set<String>`, raw JSON array, or Flutter's prefixed JSON
     * list encoding.
     */
    fun parseFlutterStringList(raw: Any?): Set<String> {
        if (raw == null) return emptySet()
        if (raw is Set<*>) {
            return raw.mapNotNull { it?.toString()?.takeIf(String::isNotBlank) }.toSet()
        }
        if (raw is Collection<*>) {
            return raw.mapNotNull { it?.toString()?.takeIf(String::isNotBlank) }.toSet()
        }
        val str = raw as? String ?: return emptySet()
        if (str.isBlank()) return emptySet()
        val jsonCandidate = when {
            str.startsWith(FLUTTER_JSON_LIST_PREFIX) -> str.removePrefix(FLUTTER_JSON_LIST_PREFIX)
            str.startsWith(FLUTTER_LIST_PREFIX) -> {
                val remainder = str.removePrefix(FLUTTER_LIST_PREFIX)
                if (remainder.trimStart().startsWith("[")) {
                    remainder
                } else {
                    // Legacy Java ObjectOutputStream base64 list — try UTF-8 JSON extraction only if present.
                    try {
                        val decoded = String(Base64.getDecoder().decode(remainder), Charsets.UTF_8)
                        val start = decoded.indexOf('[')
                        val end = decoded.lastIndexOf(']')
                        if (start >= 0 && end > start) decoded.substring(start, end + 1) else return emptySet()
                    } catch (_: Throwable) {
                        return emptySet()
                    }
                }
            }
            str.trimStart().startsWith("[") -> str
            else -> return emptySet()
        }
        return try {
            val arr = json.parseToJsonElement(jsonCandidate).jsonArray
            arr.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.takeIf(String::isNotBlank) }.toSet()
        } catch (_: Throwable) {
            emptySet()
        }
    }

    fun parseIntMapJson(raw: String?): MutableMap<String, Int> {
        if (raw.isNullOrBlank()) return mutableMapOf()
        return try {
            val obj = json.parseToJsonElement(raw).jsonObject
            val out = mutableMapOf<String, Int>()
            for ((k, v) in obj) {
                val n = (v as? JsonPrimitive)?.intOrNull ?: (v as? JsonPrimitive)?.longOrNull?.toInt()
                if (n != null) out[k] = n
            }
            out
        } catch (_: Throwable) {
            mutableMapOf()
        }
    }

    fun encodeIntMapJson(map: Map<String, Int>): String {
        val sb = StringBuilder("{")
        var first = true
        for ((k, v) in map) {
            if (!first) sb.append(',')
            first = false
            sb.append(JsonPrimitive(k).toString()).append(':').append(v)
        }
        sb.append('}')
        return sb.toString()
    }

    fun parseIsoTimestampMapJson(raw: String?): Map<String, Long> {
        if (raw.isNullOrBlank()) return emptyMap()
        return try {
            val obj = json.parseToJsonElement(raw).jsonObject
            val out = mutableMapOf<String, Long>()
            for ((k, v) in obj) {
                val tsRaw = (v as? JsonPrimitive)?.contentOrNull ?: continue
                val ms = parseIsoToEpochMs(tsRaw) ?: continue
                out[k] = ms
            }
            out
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun parseIsoToEpochMs(raw: String): Long? {
        return try {
            Instant.parse(raw).toEpochMilli()
        } catch (_: Throwable) {
            try {
                OffsetDateTime.parse(raw).toInstant().toEpochMilli()
            } catch (_: Throwable) {
                null
            }
        }
    }

    fun classifyErrorType(message: String?): String {
        val lower = message?.lowercase() ?: ""
        return when {
            "cloudflare" in lower || "challenge" in lower || "captcha" in lower || "403" in lower -> "cloudflare"
            "timeout" in lower || "timed out" in lower -> "timeout"
            "unknownhost" in lower || "connect" in lower || "network" in lower || "socket" in lower || "eof" in lower -> "network"
            else -> "source"
        }
    }

    private fun JsonObject.str(key: String): String =
        try {
            this[key]?.jsonPrimitive?.contentOrNull ?: ""
        } catch (_: Throwable) {
            ""
        }

    private fun JsonObject.int(key: String): Int =
        try {
            this[key]?.jsonPrimitive?.intOrNull ?: 0
        } catch (_: Throwable) {
            0
        }
}
