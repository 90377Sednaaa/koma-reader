package eu.kanade.tachiyomi.network

import org.junit.Assert.assertEquals
import org.junit.Test

class RateLimitPolicyTest {

    @Test
    fun relaxesIntervalForImageRequestsAndExtensions() {
        assertEquals(IMAGE_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/cdn/page", "image/webp,*/*"))
        assertEquals(IMAGE_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/uploads/01.JPG", null))
        assertEquals(IMAGE_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/uploads/02.avif", "application/octet-stream"))
        assertEquals(IMAGE_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/uploads/03.jxl", null))
    }

    @Test
    fun keepsConservativeIntervalForHtmlAndApiRequests() {
        assertEquals(DEFAULT_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/manga/123", "text/html"))
        assertEquals(DEFAULT_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/api/v2/chapters", "application/json"))
        assertEquals(DEFAULT_RATE_LIMIT_INTERVAL_MS, rateLimitIntervalMs("/search", null))
    }
}
