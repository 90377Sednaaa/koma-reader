package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Interceptor for Cloudflare anti-bot verification and bypass management.
 *
 * Mihon extensions look for an interceptor whose simple class name is
 * CloudflareInterceptor in the default client and relocate it after
 * source-specific interceptors so custom solvers can run cleanly.
 *
 * Flow: a challenge response is closed, [CloudflareSolver] tries a headless
 * WebView using the challenged request's exact User-Agent (and headers), and
 * the request is retried once with the freshly minted `cf_clearance` cookie.
 * If headless verification cannot clear it, a [CloudflareChallengeException]
 * carries the URL (and whether a human is required) up to Dart, where the
 * visible WebView is the fallback. A [RetriedCloudflare] tag guarantees at
 * most one retry per call, so a site that re-challenges every request cannot
 * cause an infinite loop.
 */
class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val response = chain.proceed(request)
        if (!isChallenge(response)) return response

        val url = request.url.toString()
        if (request.tag(RetriedCloudflare::class.java) != null) {
            response.close()
            throw CloudflareChallengeException(
                "Source blocked by Cloudflare (challenge persists after verify): $url",
                url,
            )
        }

        response.close()
        // The UA that the cookie will be bound to. ClearanceUserAgentInterceptor
        // has already substituted the solved UA when this host has one.
        val userAgent = request.header("User-Agent").orEmpty().ifBlank { DEFAULT_UA }
        // What was in the jar when the request was challenged: a different
        // value afterwards means another request already solved this host.
        val staleClearance = CloudflareSolver.clearanceValue(url)
        val result = CloudflareSolver.solve(
            url = url,
            userAgent = userAgent,
            headers = request.headers.toHeaderMap(),
            method = request.method,
            staleClearance = staleClearance,
            timeoutMs = SOLVE_TIMEOUT_MS,
        )
        if (!result.solved) {
            throw CloudflareChallengeException(
                "Source blocked by Cloudflare (${result.reason}): $url",
                url,
            )
        }

        // Application interceptors may call proceed() more than once; the
        // tag makes the second pass throw instead of solving again, so a
        // permanently challenged site cannot loop. The UA is pinned on this
        // builder too because the interceptor above is not re-entered.
        val solvedUa = ClearanceUserAgents.get(url, CloudflareSolver.clearanceValue(url))
            ?.takeIf { it.isNotBlank() }
            ?: userAgent
        val retry = request.newBuilder()
            .tag(RetriedCloudflare::class.java, RetriedCloudflare())
            .header("User-Agent", solvedUa)
            .build()
        val retried = chain.proceed(retry)
        if (isChallenge(retried)) {
            retried.close()
            throw CloudflareChallengeException(
                "Source blocked by Cloudflare (clearance rejected): $url",
                url,
            )
        }
        return retried
    }

    /** Marker on the single retried attempt; presence stops a second solve. */
    private class RetriedCloudflare

    /**
     * A challenge/blocked response is an HTTP 403/503 carrying a Cloudflare
     * `cf-mitigated: challenge` header, or a Cloudflare-served body with the
     * well-known interstitial markers. Body inspection is limited to
     * already-suspicious responses and uses [Response.peekBody], so a normal
     * pass-through body is never consumed.
     *
     * A plain `Server: cloudflare` 403 is NOT enough: Cloudflare also fronts
     * WAF blocks ("Attention Required") that no amount of cookie solving can
     * clear, and treating those as challenges only wastes eight seconds.
     */
    private fun isChallenge(response: Response): Boolean {
        val cfMitigated = response.header("cf-mitigated")
        if (cfMitigated?.contains("challenge", ignoreCase = true) == true) return true
        if (response.code != 403 && response.code != 503) return false
        val cfServer = response.header("Server").orEmpty()
            .contains("cloudflare", ignoreCase = true)
        if (!cfServer) return false
        return try {
            val preview = response.peekBody(64 * 1024).string()
            preview.contains("cf-challenge", ignoreCase = true) ||
                preview.contains("Just a moment", ignoreCase = true) ||
                preview.contains("cf-turnstile", ignoreCase = true) ||
                preview.contains("challenge-platform", ignoreCase = true)
        } catch (_: Throwable) {
            false
        }
    }

    private fun okhttp3.Headers.toHeaderMap(): Map<String, String> {
        val map = LinkedHashMap<String, String>(size)
        for (i in 0 until size) {
            map[name(i)] = value(i)
        }
        return map
    }

    private companion object {
        /** Below the 15s browse guard so the Dart UI sees the real reason. */
        const val SOLVE_TIMEOUT_MS = 8_000L
        const val DEFAULT_UA =
            "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Chrome/131.0.0.0 Mobile Safari/537.36"
    }
}
