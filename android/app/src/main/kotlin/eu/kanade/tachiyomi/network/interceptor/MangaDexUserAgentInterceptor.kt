package eu.kanade.tachiyomi.network.interceptor

import app.koma.reader.BuildConfig
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Sets a clear identifying `User-Agent` strictly on official MangaDex API/CDN
 * hosts (`api.mangadex.org` and `uploads.mangadex.org`) so requests comply with
 * MangaDex API policy without altering headers for any other extension host.
 */
class MangaDexUserAgentInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (!shouldApplyMangaDexUserAgent(request.url.host)) {
            return chain.proceed(request)
        }
        val updated = request.newBuilder()
            .header("User-Agent", MANGADEX_USER_AGENT)
            .build()
        return chain.proceed(updated)
    }

    companion object {
        val MANGADEX_USER_AGENT: String =
            "Koma/${BuildConfig.VERSION_NAME} (https://github.com/koma-reader)"

        fun shouldApplyMangaDexUserAgent(host: String?): Boolean {
            val normalized = host?.trim()?.lowercase() ?: return false
            return normalized == "api.mangadex.org" || normalized == "uploads.mangadex.org"
        }
    }
}
