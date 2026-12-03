package eu.kanade.tachiyomi.network.interceptor

import android.os.SystemClock
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.InterruptedIOException
import java.util.ArrayDeque
import java.util.concurrent.TimeUnit
import kotlin.time.Duration

/**
 * Mihon-compatible rate-limit interceptor helpers.
 *
 * Extensions configure per-client or per-host rate limits via
 * `client.newBuilder().rateLimit(permits, period, unit)` or `rateLimitHost(...)`.
 */
fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
): OkHttpClient.Builder = addInterceptor(
    HostRateLimitInterceptor(
        host = null,
        permits = permits.coerceAtLeast(1),
        periodMs = unit.toMillis(period).coerceAtLeast(1L),
    ),
)

fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Duration,
): OkHttpClient.Builder = addInterceptor(
    HostRateLimitInterceptor(
        host = null,
        permits = permits.coerceAtLeast(1),
        periodMs = period.inWholeMilliseconds.coerceAtLeast(1L),
    ),
)

fun OkHttpClient.Builder.rateLimitHost(
    url: HttpUrl,
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
): OkHttpClient.Builder = addInterceptor(
    HostRateLimitInterceptor(
        host = url.host,
        permits = permits.coerceAtLeast(1),
        periodMs = unit.toMillis(period).coerceAtLeast(1L),
    ),
)

fun OkHttpClient.Builder.rateLimitHost(
    url: HttpUrl,
    permits: Int,
    period: Duration,
): OkHttpClient.Builder = addInterceptor(
    HostRateLimitInterceptor(
        host = url.host,
        permits = permits.coerceAtLeast(1),
        periodMs = period.inWholeMilliseconds.coerceAtLeast(1L),
    ),
)

fun OkHttpClient.Builder.rateLimitHost(
    url: String,
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
): OkHttpClient.Builder = rateLimitHost(url.toHttpUrl(), permits, period, unit)

fun OkHttpClient.Builder.rateLimitHost(
    url: String,
    permits: Int,
    period: Duration,
): OkHttpClient.Builder = rateLimitHost(url.toHttpUrl(), permits, period)

private class HostRateLimitInterceptor(
    private val host: String?,
    private val permits: Int,
    private val periodMs: Long,
) : Interceptor {
    private val lock = Any()
    private val timestamps = ArrayDeque<Long>(permits)

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (host != null && !request.url.host.equals(host, ignoreCase = true)) {
            return chain.proceed(request)
        }

        val waitMs = synchronized(lock) {
            val now = SystemClock.elapsedRealtime()
            while (timestamps.isNotEmpty() && now - timestamps.peekFirst()!! >= periodMs) {
                timestamps.removeFirst()
            }
            if (timestamps.size < permits) {
                timestamps.addLast(now)
                0L
            } else {
                val oldest = timestamps.removeFirst()
                val nextSlot = (oldest + periodMs).coerceAtLeast(now)
                timestamps.addLast(nextSlot)
                (nextSlot - now).coerceAtLeast(0L)
            }
        }

        if (waitMs > 0L) {
            try {
                Thread.sleep(waitMs)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                throw InterruptedIOException("Rate-limit sleep interrupted").apply { initCause(e) }
            }
        }

        return chain.proceed(request)
    }
}
