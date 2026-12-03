package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response

/**
 * Replays the User-Agent a host's `cf_clearance` was minted with.
 *
 * Runs BEFORE [CloudflareInterceptor] so the solver reads the same UA the
 * cookie is bound to (otherwise a visible-WebView solve would be retried with
 * the extension's desktop UA and Cloudflare would reject the clearance).
 *
 * Only an entry whose recorded clearance still matches the jar is applied: a
 * stale record must not keep rewriting the UA after the cookie expired.
 */
class ClearanceUserAgentInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val url = request.url.toString()
        if (!ClearanceUserAgents.hasRecord(url)) return chain.proceed(request)
        val solvedUa = ClearanceUserAgents.get(
            url,
            CloudflareSolver.clearanceValue(url),
        ) ?: return chain.proceed(request)
        if (request.header("User-Agent") == solvedUa) return chain.proceed(request)
        return chain.proceed(
            request.newBuilder().header("User-Agent", solvedUa).build(),
        )
    }
}
