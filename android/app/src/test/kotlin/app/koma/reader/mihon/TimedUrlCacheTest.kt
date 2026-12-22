package app.koma.reader.mihon

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TimedUrlCacheTest {

    @Test
    fun returnsValueBeforeTtlAndExpiresAfterTtl() {
        var now = 1_000L
        val cache = TimedUrlCache(maxSize = 4, ttlMs = 5_000L, clockMs = { now })

        cache["s1:p1"] = "https://cdn.example/1.jpg"
        assertEquals("https://cdn.example/1.jpg", cache["s1:p1"])

        now = 6_000L
        assertEquals("https://cdn.example/1.jpg", cache["s1:p1"])

        now = 6_001L
        assertNull(cache["s1:p1"])
    }

    @Test
    fun enforcesLruBoundAndExplicitEviction() {
        var now = 0L
        val cache = TimedUrlCache(maxSize = 2, ttlMs = 60_000L, clockMs = { now })

        cache["a"] = "https://cdn.example/a.jpg"
        cache["b"] = "https://cdn.example/b.jpg"
        // Touch "a" so "b" becomes least-recently-used.
        assertEquals("https://cdn.example/a.jpg", cache["a"])

        cache["c"] = "https://cdn.example/c.jpg"
        assertNull(cache["b"])
        assertEquals("https://cdn.example/a.jpg", cache["a"])
        assertEquals("https://cdn.example/c.jpg", cache["c"])

        cache.evict("a")
        assertNull(cache["a"])
    }
}
