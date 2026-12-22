package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertEquals
import org.junit.Test

class CloudflareChallengeUrlTest {
    @Test
    fun nonGetFallsBackToOriginRootPreservingPort() {
        assertEquals(
            "https://api.example.com/",
            resolveCloudflareChallengeUrl("https://api.example.com/v1/graphql?op=list", "POST"),
        )
        assertEquals(
            "https://api.example.com:8443/",
            resolveCloudflareChallengeUrl("https://api.example.com:8443/upload", "PUT"),
        )
    }

    @Test
    fun getPreservesFullUrl() {
        val url = "https://example.com/manga/123?page=2"
        assertEquals(url, resolveCloudflareChallengeUrl(url, "GET"))
        assertEquals(url, resolveCloudflareChallengeUrl(url, "get"))
    }
}
