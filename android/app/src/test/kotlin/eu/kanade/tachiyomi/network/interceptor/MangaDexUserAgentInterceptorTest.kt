package eu.kanade.tachiyomi.network.interceptor

import app.koma.reader.BuildConfig
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    @Test
    fun setsVersionedUserAgentOnlyOnMangaDexHosts() {
        var capturedUa: String? = null
        val client = OkHttpClient.Builder()
            .addInterceptor(MangaDexUserAgentInterceptor())
            .addInterceptor { chain ->
                capturedUa = chain.request().header("User-Agent")
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body("".toResponseBody(null))
                    .build()
            }
            .build()

        client.newCall(Request.Builder().url("https://api.mangadex.org/manga").build()).execute().close()
        assertEquals(
            "Koma/${BuildConfig.VERSION_NAME} (https://github.com/koma-reader)",
            capturedUa,
        )

        capturedUa = null
        client.newCall(Request.Builder().url("https://example.com/manga").build()).execute().close()
        assertNull(capturedUa)
    }
}
