package app.koma.reader

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.util.Log
import app.koma.reader.mihon.MangaUpdateCoordinator
import app.koma.reader.mihon.MihonExtensionManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeout
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger

data class HeadlessSweepSummary(
    val checkedCount: Int,
    val newTitlesCount: Int,
    val totalNewChapters: Int,
    val errorCount: Int,
)

/**
 * Executes real headless library chapter update checks directly in Kotlin
 * from [BackgroundUpdateJobService] when Flutter is not mounted.
 *
 * Reads eligible Mihon bookmarks from `koma_store_v1.db` (WAL-safe) and
 * Flutter's `FlutterSharedPreferences`, fetches chapter lists through
 * [MihonExtensionManager] with bounded per-source concurrency and polite
 * delays, writes discovered updates into `updates` and failures into
 * `update_errors`, merges newly discovered baselines monotonically into
 * `flutter.known_latest_chapter`, and posts grouped OS notifications via
 * [LibraryUpdateNotifier].
 */
class HeadlessLibraryUpdateRunner(private val context: Context) {
    companion object {
        private const val TAG = "KomaHeadlessUpdates"
        private const val DB_NAME = "koma_store_v1.db"
        private const val FLUTTER_PREFS = "FlutterSharedPreferences"
        private const val MAX_CONCURRENT_SOURCES = 3
        private const val PER_SOURCE_DELAY_MS = 400L
        private const val PER_TITLE_TIMEOUT_MS = 15_000L
    }

    suspend fun runSweep(maxTitles: Int = 40): HeadlessSweepSummary {
        val dbFile = context.getDatabasePath(DB_NAME)
        if (!dbFile.exists()) {
            return HeadlessSweepSummary(0, 0, 0, 0)
        }

        val prefs = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
        val config = readConfig(prefs)
        val nowMs = System.currentTimeMillis()
        val knownBaselines = BackgroundUpdatePlanner.parseIntMapJson(
            prefs.getString("flutter.known_latest_chapter", null),
        )
        val readNotificationKeys = BackgroundUpdatePlanner.parseFlutterStringList(
            prefs.all["flutter.read_notifications"],
        )

        val db = try {
            SQLiteDatabase.openDatabase(
                dbFile.absolutePath,
                null,
                SQLiteDatabase.OPEN_READWRITE,
            ).apply {
                rawQuery("PRAGMA busy_timeout = 5000", null)?.close()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Unable to open $DB_NAME for headless updates", t)
            return HeadlessSweepSummary(0, 0, 0, 0)
        }

        val eligible: List<BgBookmarkRow>
        val prevNewCountByKey: Map<String, Int>
        val hasChaptersJsonCol: Boolean
        val prevChaptersJsonByKey: Map<String, String>
        try {
            eligible = loadEligibleBookmarks(db, config, nowMs, maxTitles)
            prevNewCountByKey = loadPreviousNewCounts(db)
            hasChaptersJsonCol = hasChaptersJsonColumn(db)
            prevChaptersJsonByKey = if (hasChaptersJsonCol) {
                loadPreviousChaptersJson(db)
            } else {
                emptyMap()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to query bookmarks for headless update sweep", t)
            try {
                db.close()
            } catch (_: Throwable) {}
            return HeadlessSweepSummary(0, 0, 0, 0)
        }

        if (eligible.isEmpty()) {
            try {
                db.close()
            } catch (_: Throwable) {}
            return HeadlessSweepSummary(0, 0, 0, 0)
        }

        val manager = MihonExtensionManager.getInstance(context)
        val coordinator = manager.sharedUpdateCoordinator
        val doneCounter = AtomicInteger(0)
        val checkedCounter = AtomicInteger(0)
        val errorCounter = AtomicInteger(0)
        val totalNewCounter = AtomicInteger(0)
        val notifiableItems = Collections.synchronizedList(mutableListOf<UpdateNotifItem>())
        val newBaselines = Collections.synchronizedMap(mutableMapOf<String, Int>())
        val dbLock = Any()

        try {
            val bySource = eligible.groupBy { it.sourceId }
            val liveGroups = bySource.entries.mapNotNull { (sourceKey, rows) ->
                val sourceIdLong = BackgroundUpdatePlanner.parseMihonSourceId(sourceKey)
                    ?: return@mapNotNull null
                val source = try {
                    manager.getSource(sourceIdLong)
                } catch (t: Throwable) {
                    Log.w(TAG, "Failed to load source $sourceIdLong", t)
                    null
                } ?: return@mapNotNull null
                Triple(sourceIdLong, source, rows)
            }
            val totalToCheck = liveGroups.sumOf { it.third.size }
            if (totalToCheck == 0) {
                return HeadlessSweepSummary(0, 0, 0, 0)
            }
            val semaphore = Semaphore(MAX_CONCURRENT_SOURCES)

            coroutineScope {
                liveGroups.map { (sourceIdLong, source, rows) ->
                    async(Dispatchers.IO) {
                        semaphore.withPermit {
                            for ((idx, row) in rows.withIndex()) {
                                if (idx > 0) delay(PER_SOURCE_DELAY_MS)
                                val currentStep = doneCounter.incrementAndGet()
                                LibraryUpdateNotifier.showUpdateProgress(
                                    context = context,
                                    current = currentStep,
                                    total = totalToCheck,
                                    currentTitle = row.title,
                                )
                                try {
                                    val outcome = withTimeout(PER_TITLE_TIMEOUT_MS) {
                                        var first = coordinator.fetchOrGetMangaUpdate(
                                            source = source,
                                            sourceId = sourceIdLong,
                                            mangaUrl = row.sourceKey,
                                            memoStr = null,
                                            title = row.title,
                                            fetchDetails = false,
                                            fetchChapters = true,
                                        )
                                        if (first.chaptersError == null && first.chapters.isEmpty()) {
                                            val fallback = coordinator.fetchOrGetMangaUpdate(
                                                source = source,
                                                sourceId = sourceIdLong,
                                                mangaUrl = row.sourceKey,
                                                memoStr = null,
                                                title = row.title,
                                                fetchDetails = true,
                                                fetchChapters = true,
                                            )
                                            if (fallback.chapters.isNotEmpty() || fallback.chaptersError != null) {
                                                first = fallback
                                            }
                                        }
                                        first
                                    }

                                    val chaptersErr = outcome.chaptersError
                                    if (chaptersErr != null) {
                                        throw chaptersErr
                                    }

                                    val fetched = outcome.chapters.map { ch ->
                                        BgFetchedChapter(
                                            id = ch.url,
                                            name = ch.name,
                                            number = ch.chapter_number,
                                            dateUploadMs = ch.date_upload,
                                        )
                                    }
                                    val orderedAsc = BackgroundUpdatePlanner.orderChaptersAscending(fetched)
                                    val known = knownBaselines[row.key]
                                    val delta = BackgroundUpdatePlanner.computeDelta(orderedAsc, known)
                                        ?: continue

                                    val started = row.lastChapterId.isNotEmpty() ||
                                        row.lastChapterIndex > 0 ||
                                        row.completedCount > 0
                                    val checkedAtMs = System.currentTimeMillis()
                                    val mergedPair = if (hasChaptersJsonCol) {
                                        val dismissedIds = BackgroundUpdatePlanner.dismissedChapterIdsFor(
                                            bookmarkKey = row.key,
                                            readNotificationKeys = readNotificationKeys,
                                        )
                                        BackgroundUpdatePlanner.mergeChaptersResult(
                                            existingJson = prevChaptersJsonByKey[row.key],
                                            orderedAsc = orderedAsc,
                                            knownBaseline = known,
                                            detectedAtMs = checkedAtMs,
                                            completedChapterIds = row.completedChapterIds,
                                            dismissedChapterIds = dismissedIds,
                                        )
                                    } else {
                                        null
                                    }
                                    val mergedChaptersJson = mergedPair?.first
                                    val effectiveDelta = if (mergedPair != null) {
                                        delta.copy(newCount = mergedPair.second)
                                    } else {
                                        delta
                                    }
                                    synchronized(dbLock) {
                                        upsertUpdateRow(
                                            db = db,
                                            row = row,
                                            delta = effectiveDelta,
                                            started = started,
                                            checkedAtMs = checkedAtMs,
                                            chaptersJson = mergedChaptersJson,
                                        )
                                        deleteUpdateErrorRow(db, row.key)
                                    }
                                    checkedCounter.incrementAndGet()

                                    if (effectiveDelta.shouldPersistBaseline && effectiveDelta.baselineToPersist != null) {
                                        newBaselines[row.key] = effectiveDelta.baselineToPersist
                                    }
                                    val prevNew = prevNewCountByKey[row.key] ?: 0
                                    if (effectiveDelta.newCount > prevNew) {
                                        totalNewCounter.addAndGet(effectiveDelta.newCount)
                                        notifiableItems.add(
                                            UpdateNotifItem(
                                                bookmarkKey = row.key,
                                                title = row.title,
                                                latestLabel = effectiveDelta.latestLabel,
                                                newCount = effectiveDelta.newCount,
                                            ),
                                        )
                                    }
                                } catch (ce: CancellationException) {
                                    throw ce
                                } catch (t: Throwable) {
                                    val message = t.message?.takeIf { it.isNotBlank() }
                                        ?: t.javaClass.simpleName
                                    val errType = BackgroundUpdatePlanner.classifyErrorType(message)
                                    synchronized(dbLock) {
                                        upsertUpdateErrorRow(
                                            db = db,
                                            row = row,
                                            errorType = errType,
                                            errorMessage = message,
                                            occurredAtMs = System.currentTimeMillis(),
                                        )
                                    }
                                    errorCounter.incrementAndGet()
                                }
                            }
                        }
                    }
                }.awaitAll()
            }
        } finally {
            LibraryUpdateNotifier.cancelUpdateProgress(context)
            try {
                db.close()
            } catch (_: Throwable) {}
        }

        // Persist newly seeded baselines monotonically + last check timestamp.
        try {
            val editor = prefs.edit()
            if (newBaselines.isNotEmpty()) {
                val merged = BackgroundUpdatePlanner.parseIntMapJson(
                    prefs.getString("flutter.known_latest_chapter", null),
                )
                for ((k, v) in newBaselines) {
                    val existing = merged[k]
                    if (existing == null || v > existing) {
                        merged[k] = v
                    }
                }
                editor.putString(
                    "flutter.known_latest_chapter",
                    BackgroundUpdatePlanner.encodeIntMapJson(merged),
                )
            }
            editor.putString(
                "flutter.last_updates_check",
                BackgroundUpdatePlanner.formatUtcIsoTimestamp(System.currentTimeMillis()),
            )
            editor.apply()
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to update SharedPreferences after headless sweep", t)
        }

        val itemsSnapshot = notifiableItems.toList()
        val totalNew = totalNewCounter.get()
        if (config.notifyOnNewChapters && itemsSnapshot.isNotEmpty() && totalNew > 0) {
            LibraryUpdateNotifier.showNewChaptersDetailed(
                context = context,
                items = itemsSnapshot,
                totalNewChapters = totalNew,
                hideContent = config.hideNotificationContent,
            )
        }
        val errors = errorCounter.get()
        if (errors > 0) {
            LibraryUpdateNotifier.showUpdateErrors(context, errors)
        }

        return HeadlessSweepSummary(
            checkedCount = checkedCounter.get(),
            newTitlesCount = itemsSnapshot.size,
            totalNewChapters = totalNew,
            errorCount = errors,
        )
    }

    private fun readConfig(prefs: android.content.SharedPreferences): BgUpdateConfig {
        val rawStatuses = prefs.all["flutter.update_included_statuses_v1"]
        val parsedStatuses = BackgroundUpdatePlanner.parseFlutterStringList(rawStatuses)
        val includedStatuses = if (rawStatuses != null) {
            parsedStatuses
        } else {
            val skipOnHold = prefs.getBoolean("flutter.update_skip_on_hold", true)
            val skipCompleted = prefs.getBoolean("flutter.update_skip_completed", true)
            buildSet {
                add("reading")
                add("planToRead")
                add("unset")
                if (!skipOnHold) add("onHold")
                if (!skipCompleted) {
                    add("completed")
                    add("dropped")
                }
            }
        }
        return BgUpdateConfig(
            includedStatuses = includedStatuses,
            excludedCategories = BackgroundUpdatePlanner.parseFlutterStringList(
                prefs.all["flutter.update_excluded_categories"],
            ),
            mutedKeys = BackgroundUpdatePlanner.parseFlutterStringList(
                prefs.all["flutter.muted_updates"],
            ),
            skipWithUnread = prefs.getBoolean("flutter.update_skip_unread", true),
            skipNotStarted = prefs.getBoolean("flutter.update_skip_not_started", true),
            useReleaseCadence = prefs.getBoolean("flutter.update_use_cadence", true),
            nextDueMsByKey = BackgroundUpdatePlanner.parseIsoTimestampMapJson(
                prefs.getString("flutter.update_next_due_map", null),
            ),
            notifyOnNewChapters = prefs.getBoolean("flutter.update_notify_new_chapters", true),
            hideNotificationContent = prefs.getBoolean("flutter.update_hide_notification_content", false),
        )
    }

    private fun loadEligibleBookmarks(
        db: SQLiteDatabase,
        config: BgUpdateConfig,
        nowMs: Long,
        maxTitles: Int,
    ): List<BgBookmarkRow> {
        val out = mutableListOf<BgBookmarkRow>()
        val cursor = db.rawQuery(
            "SELECT key, payload, updated_at_ms FROM bookmarks WHERE source_id LIKE 'mihon_%' ORDER BY updated_at_ms DESC",
            null,
        )
        cursor.use { c ->
            while (c.moveToNext() && out.size < maxTitles) {
                val key = c.getString(0) ?: continue
                val payload = c.getString(1) ?: continue
                val updatedAtMs = c.getLong(2)
                val row = BackgroundUpdatePlanner.parseBookmarkPayload(key, payload, updatedAtMs)
                    ?: continue
                if (BackgroundUpdatePlanner.isEligible(row, config, nowMs)) {
                    out.add(row)
                }
            }
        }
        return out
    }

    private fun loadPreviousNewCounts(db: SQLiteDatabase): Map<String, Int> {
        val out = mutableMapOf<String, Int>()
        return try {
            val cursor = db.rawQuery("SELECT bookmark_key, new_count FROM updates", null)
            cursor.use { c ->
                while (c.moveToNext()) {
                    val key = c.getString(0) ?: continue
                    out[key] = c.getInt(1)
                }
            }
            out
        } catch (_: Throwable) {
            out
        }
    }

    private fun hasChaptersJsonColumn(db: SQLiteDatabase): Boolean {
        return try {
            val cursor = db.rawQuery("PRAGMA table_info(updates)", null)
            cursor.use { c ->
                while (c.moveToNext()) {
                    if (c.getString(1) == "chapters_json") return true
                }
            }
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun loadPreviousChaptersJson(db: SQLiteDatabase): Map<String, String> {
        val out = mutableMapOf<String, String>()
        return try {
            val cursor = db.rawQuery("SELECT bookmark_key, chapters_json FROM updates", null)
            cursor.use { c ->
                while (c.moveToNext()) {
                    val key = c.getString(0) ?: continue
                    val raw = c.getString(1) ?: continue
                    out[key] = raw
                }
            }
            out
        } catch (_: Throwable) {
            out
        }
    }

    private fun upsertUpdateRow(
        db: SQLiteDatabase,
        row: BgBookmarkRow,
        delta: BgDeltaResult,
        started: Boolean,
        checkedAtMs: Long,
        chaptersJson: String? = null,
    ) {
        val values = ContentValues().apply {
            put("bookmark_key", row.key)
            put("title", row.title)
            put("cover_url", row.coverUrl)
            put("mal_id", row.malId)
            put("source_id", row.sourceId)
            put("source_key", row.sourceKey)
            put("new_count", delta.newCount)
            put("started", if (started) 1 else 0)
            put("latest_label", delta.latestLabel)
            put("latest_index", delta.latestIndex)
            put("checked_at_ms", checkedAtMs)
            if (chaptersJson != null) {
                put("chapters_json", chaptersJson)
            }
        }
        db.insertWithOnConflict("updates", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private fun upsertUpdateErrorRow(
        db: SQLiteDatabase,
        row: BgBookmarkRow,
        errorType: String,
        errorMessage: String,
        occurredAtMs: Long,
    ) {
        try {
            val values = ContentValues().apply {
                put("bookmark_key", row.key)
                put("title", row.title)
                put("cover_url", row.coverUrl)
                put("source_id", row.sourceId)
                put("source_key", row.sourceKey)
                put("error_type", errorType)
                put("error_message", errorMessage)
                put("occurred_at_ms", occurredAtMs)
            }
            db.insertWithOnConflict("update_errors", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        } catch (_: Throwable) {}
    }

    private fun deleteUpdateErrorRow(db: SQLiteDatabase, key: String) {
        try {
            db.delete("update_errors", "bookmark_key = ?", arrayOf(key))
        } catch (_: Throwable) {}
    }
}
