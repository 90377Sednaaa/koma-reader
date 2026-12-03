package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * A failed headless solve is remembered briefly so the other requests of the
 * same browse call fail fast with a real reason instead of each running their
 * own 8s WebView verify inside the 15s guard.
 */
class FailureMemoTest {
    private var now = 0L
    private val memo = FailureMemo<String>(30_000L) { now }

    @Test
    fun recentWithinTtl() {
        memo.record("h", "F")
        now = 29_999
        assertEquals("F", memo.recent("h"))
    }

    @Test
    fun expiresAfterTtl() {
        memo.record("h", "F")
        now = 30_000
        assertNull(memo.recent("h"))
    }

    @Test
    fun clearRemovesEntry() {
        memo.record("h", "F")
        memo.clear("h")
        assertNull(memo.recent("h"))
    }
}
