package eu.kanade.tachiyomi.network.interceptor

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Pure-JVM URL resolver for Cloudflare headless challenges.
 *
 * A WebView can only issue GET requests, and loading a POST/PUT endpoint as
 * GET often answers without a challenge. Non-GET requests therefore earn the
 * clearance cookie on the origin root (`/`) while preserving non-default ports.
 */
internal fun resolveCloudflareChallengeUrl(url: String, method: String): String {
    if (method.equals("GET", ignoreCase = true)) return url
    return try {
        url.toHttpUrlOrNull()?.newBuilder()
            ?.encodedPath("/")
            ?.query(null)
            ?.fragment(null)
            ?.build()
            ?.toString()
            ?: url
    } catch (_: Throwable) {
        url
    }
}
