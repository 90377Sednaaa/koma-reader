package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MangaDexUserAgentInterceptorTest {
    @Test
    fun shouldApplyOnlyForMangaDexApiAndUploads() {
        assertTrue(MangaDexUserAgentInterceptor.shouldApplyMangaDexUserAgent("api.mangadex.org"))
        assertTrue(MangaDexUserAgentInterceptor.shouldApplyMangaDexUserAgent("UPLOADS.MANGADEX.ORG"))
        assertFalse(MangaDexUserAgentInterceptor.shouldApplyMangaDexUserAgent("mangadex.org"))
        assertFalse(MangaDexUserAgentInterceptor.shouldApplyMangaDexUserAgent("example.com"))
        assertFalse(MangaDexUserAgentInterceptor.shouldApplyMangaDexUserAgent(null))
    }
}
