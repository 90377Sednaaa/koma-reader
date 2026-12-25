package eu.kanade.tachiyomi.network.interceptor

import android.os.SystemClock
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.InterruptedIOException
import java.util.ArrayDeque
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * Mihon-compatible rate-limit interceptor helpers.
 *
 * Extensions configure per-client rate limits via
 * `client.newBuilder().rateLimit(permits, period, unit)`.
 * Per-host `rateLimitHost(...)` lives in `SpecificHostRateLimitInterceptor.kt`
 * so compiled APKs calling `SpecificHostRateLimitInterceptorKt.rateLimitHost`
 * link cleanly.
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
    period: Duration = 1.seconds,
): OkHttpClient.Builder = addInterceptor(
    HostRateLimitInterceptor(
        host = null,
        permits = permits.coerceAtLeast(1),
        periodMs = period.inWholeMilliseconds.coerceAtLeast(1L),
    ),
)

internal class HostRateLimitInterceptor(
    private val host: String?,
    private val permits: Int,
    private val periodMs: Long,
) : Interceptor {
    private val lock = Any()
    private val timestamps = ArrayDeque<Long>(permits)

    override fun intercept(chain: Interceptor.Chain): Response {
        val call = chain.call()
        if (call.isCanceled()) {
            throw InterruptedIOException("Canceled before rate-limit wait")
        }
        val request = chain.request()
        if (host != null && !request.url.host.equals(host, ignoreCase = true)) {
            return chain.proceed(request)
        }

        val reservedSlot: Long
        val waitMs = synchronized(lock) {
            val now = SystemClock.elapsedRealtime()
            while (timestamps.isNotEmpty() && now - timestamps.peekFirst()!! >= periodMs) {
                timestamps.removeFirst()
            }
            if (timestamps.size < permits) {
                reservedSlot = now
                timestamps.addLast(now)
                0L
            } else {
                val oldest = timestamps.removeFirst()
                val nextSlot = (oldest + periodMs).coerceAtLeast(now)
                reservedSlot = nextSlot
                timestamps.addLast(nextSlot)
                (nextSlot - now).coerceAtLeast(0L)
            }
        }

        if (waitMs > 0L) {
            try {
                Thread.sleep(waitMs)
            } catch (e: InterruptedException) {
                releaseSlot(reservedSlot)
                Thread.currentThread().interrupt()
                throw InterruptedIOException("Rate-limit sleep interrupted").apply { initCause(e) }
            }
            if (call.isCanceled()) {
                releaseSlot(reservedSlot)
                throw InterruptedIOException("Canceled during rate-limit wait")
            }
        }

        return chain.proceed(request)
    }

    private fun releaseSlot(slot: Long) {
        synchronized(lock) {
            timestamps.removeLastOccurrence(slot)
        }
    }
}
