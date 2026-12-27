package app.koma.reader

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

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
    val completedChapterIds: Set<String> = emptySet(),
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
        if (config.excludedCategories.isNotEmpty() &&
            row.categories.isNotEmpty() &&
            row.categories.all { it in config.excludedCategories }
        ) {
            return false
        }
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
            val completedIdSet = completedIds
                ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.takeIf(String::isNotBlank) }
                ?.toSet()
                ?: emptySet()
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
                completedChapterIds = completedIdSet,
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
                        val decoded = String(decodeBase64Bytes(remainder), Charsets.UTF_8)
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

    private val isoTimestampRegex = Regex(
        """^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|z|([+-])(\d{2}):?(\d{2}))?$""",
    )

    private fun base64Value(ch: Char): Int = when (ch) {
        in 'A'..'Z' -> ch - 'A'
        in 'a'..'z' -> ch - 'a' + 26
        in '0'..'9' -> ch - '0' + 52
        '+' -> 62
        '/' -> 63
        else -> -1
    }

    /** Pure-Kotlin RFC-4648 Base64 decoder (API 24+ safe without java.util.Base64). */
    internal fun decodeBase64Bytes(input: String): ByteArray {
        val cleaned = buildString(input.length) {
            for (ch in input) {
                if (!ch.isWhitespace()) append(ch)
            }
        }
        if (cleaned.isEmpty()) return ByteArray(0)
        if (cleaned.length % 4 != 0) {
            throw IllegalArgumentException("Invalid Base64 length")
        }
        var padding = 0
        if (cleaned.endsWith("==")) padding = 2 else if (cleaned.endsWith("=")) padding = 1
        val out = ByteArray((cleaned.length / 4) * 3 - padding)
        var outIndex = 0
        var i = 0
        while (i < cleaned.length) {
            val c0 = base64Value(cleaned[i])
            val c1 = base64Value(cleaned[i + 1])
            val ch2 = cleaned[i + 2]
            val ch3 = cleaned[i + 3]
            val isLastBlock = i + 4 == cleaned.length
            val pad2 = ch2 == '='
            val pad3 = ch3 == '='
            if (c0 < 0 || c1 < 0) throw IllegalArgumentException("Invalid Base64 character")
            if (pad2 && (!isLastBlock || !pad3)) throw IllegalArgumentException("Invalid Base64 padding")
            if (pad3 && !isLastBlock) throw IllegalArgumentException("Invalid Base64 padding")
            val c2 = if (pad2) 0 else base64Value(ch2)
            val c3 = if (pad3) 0 else base64Value(ch3)
            if (c2 < 0 || c3 < 0) throw IllegalArgumentException("Invalid Base64 character")
            val triple = (c0 shl 18) or (c1 shl 12) or (c2 shl 6) or c3
            out[outIndex++] = ((triple shr 16) and 0xFF).toByte()
            if (!pad2) out[outIndex++] = ((triple shr 8) and 0xFF).toByte()
            if (!pad3) out[outIndex++] = (triple and 0xFF).toByte()
            i += 4
        }
        return out
    }

    /** Formats [epochMs] as a UTC ISO-8601 string (API 24+ safe without java.time). */
    fun formatUtcIsoTimestamp(epochMs: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date(epochMs))
    }

    /** Parses ISO-8601 UTC / offset / Dart microsecond timestamps without java.time. */
    internal fun parseIsoToEpochMs(raw: String): Long? {
        val match = isoTimestampRegex.matchEntire(raw.trim()) ?: return null
        return try {
            val year = match.groupValues[1].toInt()
            val month = match.groupValues[2].toInt()
            val day = match.groupValues[3].toInt()
            val hour = match.groupValues[4].toInt()
            val minute = match.groupValues[5].toInt()
            val second = match.groupValues[6].toInt()
            val fraction = match.groupValues[7]
            val millis = if (fraction.isEmpty()) {
                0
            } else {
                fraction.take(3).padEnd(3, '0').toInt()
            }
            val cal = GregorianCalendar(TimeZone.getTimeZone("UTC")).apply {
                isLenient = false
                clear()
                set(year, month - 1, day, hour, minute, second)
                set(Calendar.MILLISECOND, millis)
            }
            var epochMs = cal.timeInMillis
            val sign = match.groupValues[9]
            if (sign.isNotEmpty()) {
                val offsetHours = match.groupValues[10].toInt()
                val offsetMinutes = match.groupValues[11].toInt()
                if (offsetHours > 23 || offsetMinutes > 59) return null
                val offsetMs = (offsetHours * 60L + offsetMinutes) * 60_000L
                epochMs = if (sign == "+") epochMs - offsetMs else epochMs + offsetMs
            }
            epochMs
        } catch (_: Throwable) {
            null
        }
    }

    fun formatChapterLabel(ch: BgFetchedChapter): String {
        val trimmed = ch.name.trim()
        if (trimmed.isNotEmpty()) {
            if (ch.number > 0f) {
                val lower = trimmed.lowercase()
                val numStr = if (ch.number == ch.number.toInt().toFloat()) {
                    ch.number.toInt().toString()
                } else {
                    String.format(java.util.Locale.US, "%.1f", ch.number)
                }
                val startsWithMarker = lower.startsWith("ch") ||
                    lower.startsWith("#") ||
                    lower.startsWith(numStr)
                if (!startsWithMarker) {
                    return "Chapter $numStr: $trimmed"
                }
            }
            return trimmed
        }
        if (ch.number > 0f) {
            val numStr = if (ch.number == ch.number.toInt().toFloat()) {
                ch.number.toInt().toString()
            } else {
                String.format(java.util.Locale.US, "%.1f", ch.number)
            }
            return "Chapter $numStr"
        }
        return "Chapter"
    }

    /**
     * Merges previously persisted per-chapter JSON entries with newly detected
     * chapters (`orderedAsc[known+1..latestIndex]`), matching Dart's
     * `ChapterUpdateEntry.fromJson` schema and capping at 50 entries.
     */
    fun mergeChaptersJson(
        existingJson: String?,
        orderedAsc: List<BgFetchedChapter>,
        knownBaseline: Int?,
        detectedAtMs: Long,
        maxEntries: Int = 50,
        completedChapterIds: Set<String> = emptySet(),
        dismissedChapterIds: Set<String> = emptySet(),
    ): String {
        return mergeChaptersResult(
            existingJson = existingJson,
            orderedAsc = orderedAsc,
            knownBaseline = knownBaseline,
            detectedAtMs = detectedAtMs,
            maxEntries = maxEntries,
            completedChapterIds = completedChapterIds,
            dismissedChapterIds = dismissedChapterIds,
        ).first
    }

    /**
     * Like [mergeChaptersJson], returning `(json, count)` so callers can keep
     * `updates.new_count` aligned with the actual unread/undismissed chapter
     * entries instead of resurrecting completed chapters as legacy aggregates.
     */
    fun mergeChaptersResult(
        existingJson: String?,
        orderedAsc: List<BgFetchedChapter>,
        knownBaseline: Int?,
        detectedAtMs: Long,
        maxEntries: Int = 50,
        completedChapterIds: Set<String> = emptySet(),
        dismissedChapterIds: Set<String> = emptySet(),
    ): Pair<String, Int> {
        val byId = LinkedHashMap<String, JsonObject>()
        if (!existingJson.isNullOrBlank() && existingJson != "[]") {
            try {
                val arr = json.parseToJsonElement(existingJson).jsonArray
                for (el in arr) {
                    val obj = el as? JsonObject ?: continue
                    val id = obj.str("id")
                    if (id.isNotEmpty() && id !in completedChapterIds && id !in dismissedChapterIds) {
                        byId[id] = obj
                    }
                }
            } catch (_: Throwable) {}
        }
        if (knownBaseline != null && orderedAsc.size - 1 > knownBaseline) {
            val start = (knownBaseline + 1).coerceIn(0, orderedAsc.size)
            for (i in start until orderedAsc.size) {
                val ch = orderedAsc[i]
                if (ch.id.isBlank() ||
                    ch.id in completedChapterIds ||
                    ch.id in dismissedChapterIds ||
                    byId.containsKey(ch.id)
                ) {
                    continue
                }
                byId[ch.id] = buildJsonObject {
                    put("id", ch.id)
                    put("label", formatChapterLabel(ch))
                    put("number", ch.number.toDouble())
                    put("index", i)
                    put("detectedAtMs", detectedAtMs)
                    if (ch.dateUploadMs > 0L) {
                        put("publishedAtMs", ch.dateUploadMs)
                    }
                }
            }
        }
        val sorted = byId.values.sortedWith(
            compareByDescending<JsonObject> {
                try {
                    it["detectedAtMs"]?.jsonPrimitive?.longOrNull ?: 0L
                } catch (_: Throwable) {
                    0L
                }
            }.thenByDescending { it.int("index") },
        ).take(maxEntries)
        val encoded = buildJsonArray {
            for (obj in sorted) add(obj)
        }.toString()
        return encoded to sorted.size
    }

    /**
     * Extracts dismissed chapter IDs for [bookmarkKey] from Flutter's
     * `read_notifications` key set (`ch:<bookmarkKey>:<chapterId>`).
     */
    fun dismissedChapterIdsFor(
        bookmarkKey: String,
        readNotificationKeys: Set<String>,
    ): Set<String> {
        if (readNotificationKeys.isEmpty()) return emptySet()
        val prefix = "ch:$bookmarkKey:"
        val out = mutableSetOf<String>()
        for (k in readNotificationKeys) {
            if (k.startsWith(prefix) && k.length > prefix.length) {
                out.add(k.substring(prefix.length))
            }
        }
        return out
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
