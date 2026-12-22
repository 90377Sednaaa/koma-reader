package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundUpdatePlannerTest {
    private fun sampleRow(
        key: String = "m123:abc",
        sourceId: String = "mihon_123",
        sourceKey: String = "/manga/abc",
        status: String = "reading",
        categories: List<String> = emptyList(),
        chapterCount: Int = 10,
        completedCount: Int = 10,
        lastChapterId: String = "ch10",
        lastChapterIndex: Int = 9,
        updateStrategy: Int = 0,
    ) = BgBookmarkRow(
        key = key,
        title = "Sample Manga",
        coverUrl = "https://example.com/c.jpg",
        sourceId = sourceId,
        sourceKey = sourceKey,
        status = status,
        categories = categories,
        chapterCount = chapterCount,
        completedCount = completedCount,
        lastChapterId = lastChapterId,
        lastChapterIndex = lastChapterIndex,
        updateStrategy = updateStrategy,
        malId = 0,
        updatedAtMs = 1_000L,
    )

    private fun sampleConfig(
        includedStatuses: Set<String> = setOf("reading", "planToRead", "unset"),
        excludedCategories: Set<String> = emptySet(),
        mutedKeys: Set<String> = emptySet(),
        skipWithUnread: Boolean = true,
        skipNotStarted: Boolean = true,
        useReleaseCadence: Boolean = true,
        nextDueMsByKey: Map<String, Long> = emptyMap(),
    ) = BgUpdateConfig(
        includedStatuses = includedStatuses,
        excludedCategories = excludedCategories,
        mutedKeys = mutedKeys,
        skipWithUnread = skipWithUnread,
        skipNotStarted = skipNotStarted,
        useReleaseCadence = useReleaseCadence,
        nextDueMsByKey = nextDueMsByKey,
        notifyOnNewChapters = true,
        hideNotificationContent = false,
    )

    @Test
    fun `isEligible enforces mihon source, status, mute, category, onlyFetchOnce, smart filters, and cadence`() {
        val now = 10_000L
        assertTrue(BackgroundUpdatePlanner.isEligible(sampleRow(), sampleConfig(), now))

        // Non-mihon / local rejected
        assertFalse(
            BackgroundUpdatePlanner.isEligible(sampleRow(sourceId = "local"), sampleConfig(), now),
        )
        // Muted rejected
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(),
                sampleConfig(mutedKeys = setOf("m123:abc")),
                now,
            ),
        )
        // Excluded category rejected
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(categories = listOf("Paused")),
                sampleConfig(excludedCategories = setOf("Paused")),
                now,
            ),
        )
        // Excluded status rejected
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(status = "completed"),
                sampleConfig(),
                now,
            ),
        )
        // ONLY_FETCH_ONCE rejected once chapters exist
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(updateStrategy = 1, chapterCount = 5, completedCount = 5),
                sampleConfig(),
                now,
            ),
        )
        // Unstarted rejected when skipNotStarted = true
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(lastChapterId = "", lastChapterIndex = 0, completedCount = 0),
                sampleConfig(skipNotStarted = true),
                now,
            ),
        )
        // Unread rejected when skipWithUnread = true
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(chapterCount = 10, completedCount = 4),
                sampleConfig(skipWithUnread = true),
                now,
            ),
        )
        // Future next-due rejected when useReleaseCadence = true
        assertFalse(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(),
                sampleConfig(nextDueMsByKey = mapOf("m123:abc" to now + 5_000L)),
                now,
            ),
        )
        // Past next-due accepted
        assertTrue(
            BackgroundUpdatePlanner.isEligible(
                sampleRow(),
                sampleConfig(nextDueMsByKey = mapOf("m123:abc" to now - 1L)),
                now,
            ),
        )
    }

    @Test
    fun `orderChaptersAscending reverses descending chapter list and keeps ascending list`() {
        val desc = listOf(
            BgFetchedChapter("c3", "Ch. 3", 3f, 0L),
            BgFetchedChapter("c2", "Ch. 2", 2f, 0L),
            BgFetchedChapter("c1", "Ch. 1", 1f, 0L),
        )
        val ordered = BackgroundUpdatePlanner.orderChaptersAscending(desc)
        assertEquals(listOf("c1", "c2", "c3"), ordered.map { it.id })

        val asc = listOf(
            BgFetchedChapter("c1", "Ch. 1", 1f, 0L),
            BgFetchedChapter("c2", "Ch. 2", 2f, 0L),
        )
        assertEquals(listOf("c1", "c2"), BackgroundUpdatePlanner.orderChaptersAscending(asc).map { it.id })
    }

    @Test
    fun `computeDelta seeds baseline silently on first sight and counts new chapters thereafter`() {
        val chapters = listOf(
            BgFetchedChapter("c1", "Ch. 1", 1f, 0L),
            BgFetchedChapter("c2", "Ch. 2", 2f, 0L),
            BgFetchedChapter("c3", "Ch. 3", 3f, 0L),
        )
        val first = BackgroundUpdatePlanner.computeDelta(chapters, knownBaselineIndex = null)
        assertNotNull(first)
        assertEquals(0, first!!.newCount)
        assertTrue(first.shouldPersistBaseline)
        assertEquals(2, first.baselineToPersist)
        assertEquals("Ch. 3", first.latestLabel)

        val second = BackgroundUpdatePlanner.computeDelta(chapters, knownBaselineIndex = 0)
        assertNotNull(second)
        assertEquals(2, second!!.newCount)
        assertFalse(second.shouldPersistBaseline)
        assertNull(second.baselineToPersist)

        val clamped = BackgroundUpdatePlanner.computeDelta(chapters, knownBaselineIndex = 10)
        assertEquals(0, clamped!!.newCount)
        assertNull(BackgroundUpdatePlanner.computeDelta(emptyList(), null))
    }

    @Test
    fun `parseBookmarkPayload and parseFlutterStringList handle standard payloads`() {
        val payload = """
            {
              "title": "Dungeon Meshi",
              "coverUrl": "https://img/cover.jpg",
              "sourceId": "mihon_42",
              "sourceKey": "/manga/dm",
              "status": "reading",
              "categories": ["Favorites", "Weekly"],
              "chapterCount": 97,
              "completedChapterIds": ["1","2","3"],
              "lastChapterId": "3",
              "lastChapterIndex": 2,
              "updateStrategy": 0,
              "malId": 85781
            }
        """.trimIndent()
        val parsed = BackgroundUpdatePlanner.parseBookmarkPayload("m42:dm", payload, 5000L)
        assertNotNull(parsed)
        assertEquals("Dungeon Meshi", parsed!!.title)
        assertEquals(3, parsed.completedCount)
        assertEquals(listOf("Favorites", "Weekly"), parsed.categories)
        assertEquals(85781, parsed.malId)

        val prefixed = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![\"reading\",\"planToRead\"]"
        assertEquals(
            setOf("reading", "planToRead"),
            BackgroundUpdatePlanner.parseFlutterStringList(prefixed),
        )
        assertEquals(
            setOf("Muted"),
            BackgroundUpdatePlanner.parseFlutterStringList(setOf("Muted")),
        )
    }

    @Test
    fun `classifyErrorType categorizes cloudflare timeout network and source errors`() {
        assertEquals("cloudflare", BackgroundUpdatePlanner.classifyErrorType("HTTP 403 Cloudflare challenge"))
        assertEquals("timeout", BackgroundUpdatePlanner.classifyErrorType("Socket timed out after 15s"))
        assertEquals("network", BackgroundUpdatePlanner.classifyErrorType("UnknownHostException: example.com"))
        assertEquals("source", BackgroundUpdatePlanner.classifyErrorType("Selector returned empty"))
    }

    @Test
    fun `int map json roundtrip preserves baselines`() {
        val encoded = BackgroundUpdatePlanner.encodeIntMapJson(mapOf("a:1" to 5, "b:2" to 42))
        val decoded = BackgroundUpdatePlanner.parseIntMapJson(encoded)
        assertEquals(5, decoded["a:1"])
        assertEquals(42, decoded["b:2"])
    }
}
