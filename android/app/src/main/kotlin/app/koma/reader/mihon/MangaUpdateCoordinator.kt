package app.koma.reader.mihon

import eu.kanade.tachiyomi.network.interceptor.CloudflareChallengeException
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Coordinates `Source.getMangaUpdate` calls across `getDetails` and
 * `getChapters`:
 *
 * 1. **Per-manga mutual exclusion:** Mihon 1.6 extensions forbid concurrent
 *    `getMangaUpdate` calls for the same manga (throwing
 *    `IllegalStateException: getMangaUpdate must not be called concurrently
 *    for same manga`). A reference-counted per-manga [Mutex] serializes
 *    different halves (`getDetails` vs `getChapters`) and isolates combined
 *    failures sequentially instead of concurrently.
 * 2. **Single-flight deduplication:** Concurrent callers requesting the exact
 *    same half (`d-`, `-c`, or `dc`) share a single in-flight [Deferred].
 * 3. **Half-merging cache:** Valid details and valid chapters are merged into
 *    the same 60-second cache entry so a subsequent `getChapters` call never
 *    evicts freshly cached details (and vice versa).
 */
class MangaUpdateCoordinator(
    private val scope: CoroutineScope,
    private val cacheEpochProvider: () -> Long,
    private val readMemo: (String) -> JsonObject?,
    private val writeMemo: (String, JsonObject) -> Unit,
    private val onWarn: (String) -> Unit = {},
    private val clockMs: () -> Long = System::currentTimeMillis,
    private val cacheTtlMs: Long = 60_000L,
) {
    data class MangaUpdateOutcome(
        val manga: SManga,
        val chapters: List<SChapter>,
        val detailsError: Throwable? = null,
        val chaptersError: Throwable? = null,
    )

    private data class CachedMangaUpdate(
        val manga: SManga,
        val chapters: List<SChapter>,
        val detailsValid: Boolean,
        val chaptersValid: Boolean,
        val detailsTimestamp: Long,
        val chaptersTimestamp: Long,
    )

    private class RefCountedMutex {
        val mutex = Mutex()
        var refs = 0
    }

    private val updateCache = java.util.Collections.synchronizedMap(
        object : LinkedHashMap<String, CachedMangaUpdate>(64, 0.75f, true) {
            override fun removeEldestEntry(
                eldest: MutableMap.MutableEntry<String, CachedMangaUpdate>?
            ): Boolean = size > 64
        }
    )

    private val inFlightUpdates = ConcurrentHashMap<String, Deferred<MangaUpdateOutcome>>()
    private val perMangaLocks = ConcurrentHashMap<String, RefCountedMutex>()

    fun clearCache(clearInFlight: Boolean = false) {
        updateCache.clear()
        if (clearInFlight) {
            inFlightUpdates.clear()
        }
    }

    suspend fun fetchOrGetMangaUpdate(
        source: Source,
        sourceId: Long,
        mangaUrl: String,
        memoStr: String?,
        title: String? = null,
        fetchDetails: Boolean = true,
        fetchChapters: Boolean = true,
    ): MangaUpdateOutcome {
        val cacheKey = "$sourceId:manga:$mangaUrl"
        cachedOutcomeIfFresh(cacheKey, fetchDetails, fetchChapters)?.let { return it }

        val flightKey = "$cacheKey|" +
            (if (fetchDetails) "d" else "-") +
            (if (fetchChapters) "c" else "-")
        val sharedDeferred = inFlightUpdates.compute(flightKey) { _, existing ->
            if (existing != null && existing.isActive) {
                existing
            } else {
                lateinit var created: Deferred<MangaUpdateOutcome>
                created = scope.async(start = CoroutineStart.LAZY) {
                    withPerMangaLock(cacheKey) {
                        // Re-check cache after waiting on a sibling call (e.g. a
                        // combined `dc` fetch may have populated our half), and
                        // apply the timeout only once we actually hold the lock.
                        cachedOutcomeIfFresh(cacheKey, fetchDetails, fetchChapters)
                            ?: withTimeout(25_000L) {
                                executeMangaUpdate(
                                    source = source,
                                    cacheKey = cacheKey,
                                    mangaUrl = mangaUrl,
                                    memoStr = memoStr,
                                    title = title,
                                    fetchDetails = fetchDetails,
                                    fetchChapters = fetchChapters,
                                )
                            }
                    }
                }
                created.invokeOnCompletion {
                    inFlightUpdates.remove(flightKey, created)
                }
                created
            }
        }!!
        sharedDeferred.start()

        return sharedDeferred.await()
    }

    private suspend inline fun <T> withPerMangaLock(
        cacheKey: String,
        block: () -> T,
    ): T {
        val holder = perMangaLocks.compute(cacheKey) { _, existing ->
            (existing ?: RefCountedMutex()).also { it.refs++ }
        }!!
        try {
            return holder.mutex.withLock { block() }
        } finally {
            perMangaLocks.computeIfPresent(cacheKey) { _, existing ->
                if (existing !== holder) {
                    existing
                } else {
                    existing.refs--
                    if (existing.refs <= 0) null else existing
                }
            }
        }
    }

    private fun cachedOutcomeIfFresh(
        cacheKey: String,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): MangaUpdateOutcome? {
        val cached = updateCache[cacheKey] ?: return null
        val now = clockMs()
        val detailsFresh = cached.detailsValid && (now - cached.detailsTimestamp < cacheTtlMs)
        val chaptersFresh = cached.chaptersValid && (now - cached.chaptersTimestamp < cacheTtlMs)
        val satisfiesCaller =
            (!fetchDetails || detailsFresh) &&
                (!fetchChapters || chaptersFresh)
        return if (satisfiesCaller) {
            MangaUpdateOutcome(cached.manga, cached.chapters)
        } else {
            null
        }
    }

    private suspend fun executeMangaUpdate(
        source: Source,
        cacheKey: String,
        mangaUrl: String,
        memoStr: String?,
        title: String?,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): MangaUpdateOutcome {
        val epochAtStart = cacheEpochProvider()
        val smanga = SManga.create().apply {
            url = mangaUrl
            if (!title.isNullOrEmpty()) {
                this.title = title
            }
            if (!memoStr.isNullOrEmpty()) {
                try {
                    memo = Json.parseToJsonElement(memoStr).jsonObject
                } catch (_: Exception) {}
            } else {
                readMemo(cacheKey)?.let { memo = it }
            }
        }

        var detailsErr: Throwable? = null
        var chaptersErr: Throwable? = null
        val update = try {
            source.getMangaUpdate(
                smanga,
                emptyList(),
                fetchDetails = fetchDetails,
                fetchChapters = fetchChapters,
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: CloudflareChallengeException) {
            throw e
        } catch (e: Throwable) {
            if (fetchDetails && fetchChapters) {
                // Isolate details vs. chapters failures sequentially so we
                // never invoke `getMangaUpdate` concurrently for the same manga.
                onWarn("Combined getMangaUpdate failed, isolating details/chapters: ${e.message}")
                val isolatedManga = try {
                    source.getMangaUpdate(
                        smanga,
                        emptyList(),
                        fetchDetails = true,
                        fetchChapters = false,
                    ).manga
                } catch (ce: CancellationException) {
                    throw ce
                } catch (cf: CloudflareChallengeException) {
                    throw cf
                } catch (t: Throwable) {
                    detailsErr = t
                    smanga
                }
                val isolatedChapters = try {
                    source.getMangaUpdate(
                        smanga,
                        emptyList(),
                        fetchDetails = false,
                        fetchChapters = true,
                    ).chapters
                } catch (ce: CancellationException) {
                    throw ce
                } catch (cf: CloudflareChallengeException) {
                    throw cf
                } catch (t: Throwable) {
                    chaptersErr = t
                    emptyList()
                }
                SMangaUpdate(isolatedManga, isolatedChapters)
            } else {
                if (fetchDetails) detailsErr = e
                if (fetchChapters) chaptersErr = e
                SMangaUpdate(smanga, emptyList())
            }
        }

        // Merge whichever halves were actually fetched and succeeded cleanly
        // with any still-fresh complementary half in the cache.
        val now = clockMs()
        val detailsValid = fetchDetails && detailsErr == null
        val chaptersValid = fetchChapters && chaptersErr == null && update.chapters.isNotEmpty()
        if (cacheEpochProvider() == epochAtStart) {
            if (update.manga.memo.isNotEmpty()) {
                writeMemo(cacheKey, update.manga.memo)
            }
            if (detailsValid || chaptersValid) {
                synchronized(updateCache) {
                    val prev = updateCache[cacheKey]
                    val prevDetailsFresh =
                        prev != null && prev.detailsValid && (now - prev.detailsTimestamp < cacheTtlMs)
                    val prevChaptersFresh =
                        prev != null && prev.chaptersValid && (now - prev.chaptersTimestamp < cacheTtlMs)

                    updateCache[cacheKey] = CachedMangaUpdate(
                        manga = if (detailsValid) update.manga else if (prevDetailsFresh) prev!!.manga else update.manga,
                        chapters = if (chaptersValid) update.chapters else if (prevChaptersFresh) prev!!.chapters else update.chapters,
                        detailsValid = detailsValid || prevDetailsFresh,
                        chaptersValid = chaptersValid || prevChaptersFresh,
                        detailsTimestamp = if (detailsValid) now else if (prevDetailsFresh) prev!!.detailsTimestamp else 0L,
                        chaptersTimestamp = if (chaptersValid) now else if (prevChaptersFresh) prev!!.chaptersTimestamp else 0L,
                    )
                }
            }
        }

        return MangaUpdateOutcome(
            manga = update.manga,
            chapters = update.chapters,
            detailsError = detailsErr,
            chaptersError = chaptersErr,
        )
    }
}
