package app.koma.reader.mihon

import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

class MangaUpdateCoordinatorTest {

    private class StrictFakeSource(
        private val delayMs: Long = 40L,
        private val failCombined: Boolean = false,
        private val failDetails: Boolean = false,
        private val failChapters: Boolean = false,
    ) : Source {
        override val id: Long = 1001L
        override val name: String = "StrictFake"
        override val supportsLatest: Boolean = false

        val callCount = AtomicInteger(0)
        val maxConcurrentOverall = AtomicInteger(0)
        private val activeOverall = AtomicInteger(0)
        private val activeByUrl = ConcurrentHashMap<String, Boolean>()

        override suspend fun getPopularManga(page: Int): MangasPage = MangasPage(emptyList(), false)
        override suspend fun getLatestUpdates(page: Int): MangasPage = MangasPage(emptyList(), false)
        override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
            MangasPage(emptyList(), false)
        override suspend fun getPageList(chapter: SChapter): List<Page> = emptyList()

        override suspend fun getMangaUpdate(
            manga: SManga,
            chapters: List<SChapter>,
            fetchDetails: Boolean,
            fetchChapters: Boolean,
        ): SMangaUpdate {
            if (activeByUrl.putIfAbsent(manga.url, true) != null) {
                throw IllegalStateException(
                    "getMangaUpdate must not be called concurrently for same manga"
                )
            }
            val nowOverall = activeOverall.incrementAndGet()
            maxConcurrentOverall.accumulateAndGet(nowOverall, Math::max)
            callCount.incrementAndGet()
            try {
                delay(delayMs)
                if (failCombined && fetchDetails && fetchChapters) {
                    throw RuntimeException("combined endpoint failed")
                }
                if (failDetails && fetchDetails) {
                    throw RuntimeException("details failed")
                }
                if (failChapters && fetchChapters) {
                    throw RuntimeException("chapters failed")
                }
                val outManga = SManga.create().apply {
                    url = manga.url
                    title = manga.title.ifEmpty { "Title ${manga.url}" }
                    if (fetchDetails) {
                        description = "Synopsis for ${manga.url}"
                        author = "Author A"
                        initialized = true
                    }
                }
                val outChapters = if (fetchChapters) {
                    listOf(
                        SChapter.create().apply {
                            url = "${manga.url}/ch1"
                            name = "Chapter 1"
                            chapter_number = 1f
                        }
                    )
                } else {
                    emptyList()
                }
                return SMangaUpdate(outManga, outChapters)
            } finally {
                activeOverall.decrementAndGet()
                activeByUrl.remove(manga.url)
            }
        }
    }

    @Test
    fun serializesConcurrentDetailsAndChaptersForSameMangaAndMergesCache() = runBlocking {
        val source = StrictFakeSource(delayMs = 50L)
        val memos = ConcurrentHashMap<String, JsonObject>()
        val coordinator = MangaUpdateCoordinator(
            scope = this,
            cacheEpochProvider = { 1L },
            readMemo = { memos[it] },
            writeMemo = { k, v -> memos[k] = v },
        )

        val detailsDeferred = async(Dispatchers.Default) {
            coordinator.fetchOrGetMangaUpdate(
                source = source,
                sourceId = source.id,
                mangaUrl = "/manga/1",
                memoStr = null,
                fetchDetails = true,
                fetchChapters = false,
            )
        }
        val chaptersDeferred = async(Dispatchers.Default) {
            coordinator.fetchOrGetMangaUpdate(
                source = source,
                sourceId = source.id,
                mangaUrl = "/manga/1",
                memoStr = null,
                fetchDetails = false,
                fetchChapters = true,
            )
        }

        val (detailsOutcome, chaptersOutcome) = awaitAll(detailsDeferred, chaptersDeferred)

        assertNull(detailsOutcome.detailsError)
        assertNull(chaptersOutcome.chaptersError)
        assertEquals("Synopsis for /manga/1", detailsOutcome.manga.description)
        assertEquals(1, chaptersOutcome.chapters.size)
        assertEquals(2, source.callCount.get())

        // Both halves must be preserved in cache (second half did not clobber first).
        val cachedCombined = coordinator.fetchOrGetMangaUpdate(
            source = source,
            sourceId = source.id,
            mangaUrl = "/manga/1",
            memoStr = null,
            fetchDetails = true,
            fetchChapters = true,
        )
        assertEquals("Synopsis for /manga/1", cachedCombined.manga.description)
        assertEquals(1, cachedCombined.chapters.size)
        assertEquals(2, source.callCount.get())
    }

    @Test
    fun deduplicatesIdenticalInFlightChapterRequests() = runBlocking {
        val source = StrictFakeSource(delayMs = 60L)
        val coordinator = MangaUpdateCoordinator(
            scope = this,
            cacheEpochProvider = { 1L },
            readMemo = { null },
            writeMemo = { _, _ -> },
        )

        val calls = List(4) {
            async(Dispatchers.Default) {
                coordinator.fetchOrGetMangaUpdate(
                    source = source,
                    sourceId = source.id,
                    mangaUrl = "/manga/same",
                    memoStr = null,
                    fetchDetails = false,
                    fetchChapters = true,
                )
            }
        }
        val outcomes = calls.awaitAll()
        assertTrue(outcomes.all { it.chaptersError == null && it.chapters.size == 1 })
        assertEquals(1, source.callCount.get())
    }

    @Test
    fun isolatesCombinedFailureSequentiallyWithoutConcurrentOverlap() = runBlocking {
        val source = StrictFakeSource(delayMs = 30L, failCombined = true, failDetails = true)
        val coordinator = MangaUpdateCoordinator(
            scope = this,
            cacheEpochProvider = { 1L },
            readMemo = { null },
            writeMemo = { _, _ -> },
        )

        val outcome = coordinator.fetchOrGetMangaUpdate(
            source = source,
            sourceId = source.id,
            mangaUrl = "/manga/combined-fail",
            memoStr = null,
            fetchDetails = true,
            fetchChapters = true,
        )

        assertNotNull(outcome.detailsError)
        assertNull(outcome.chaptersError)
        assertEquals(1, outcome.chapters.size)
        // 1 combined attempt + 1 details attempt + 1 chapters attempt = 3 sequential calls.
        assertEquals(3, source.callCount.get())
    }

    @Test
    fun singleHalfFailureDoesNotDoubleCallSource() = runBlocking {
        val source = StrictFakeSource(delayMs = 10L, failChapters = true)
        val coordinator = MangaUpdateCoordinator(
            scope = this,
            cacheEpochProvider = { 1L },
            readMemo = { null },
            writeMemo = { _, _ -> },
        )

        val outcome = coordinator.fetchOrGetMangaUpdate(
            source = source,
            sourceId = source.id,
            mangaUrl = "/manga/single-fail",
            memoStr = null,
            fetchDetails = false,
            fetchChapters = true,
        )

        assertNotNull(outcome.chaptersError)
        assertEquals(1, source.callCount.get())
    }

    @Test
    fun differentMangaUrlsStillRunConcurrently() = runBlocking {
        val source = StrictFakeSource(delayMs = 80L)
        val coordinator = MangaUpdateCoordinator(
            scope = this,
            cacheEpochProvider = { 1L },
            readMemo = { null },
            writeMemo = { _, _ -> },
        )

        val a = async(Dispatchers.Default) {
            coordinator.fetchOrGetMangaUpdate(
                source = source,
                sourceId = source.id,
                mangaUrl = "/manga/a",
                memoStr = null,
                fetchDetails = false,
                fetchChapters = true,
            )
        }
        val b = async(Dispatchers.Default) {
            coordinator.fetchOrGetMangaUpdate(
                source = source,
                sourceId = source.id,
                mangaUrl = "/manga/b",
                memoStr = null,
                fetchDetails = false,
                fetchChapters = true,
            )
        }
        awaitAll(a, b)
        assertTrue(
            "Expected distinct mangas to run in parallel, got maxConcurrent=${source.maxConcurrentOverall.get()}",
            source.maxConcurrentOverall.get() >= 2,
        )
    }
}
