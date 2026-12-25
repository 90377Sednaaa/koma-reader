package eu.kanade.tachiyomi.network.interceptor

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * Mihon-compatible `SpecificHostRateLimitInterceptorKt` facade.
 *
 * Compiled Tachiyomi/Mihon extension APKs bind `rateLimitHost(...)` to this
 * exact JVM facade class (`eu.kanade.tachiyomi.network.interceptor.SpecificHostRateLimitInterceptorKt`).
 */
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
    period: Duration = 1.seconds,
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
    period: Duration = 1.seconds,
): OkHttpClient.Builder = rateLimitHost(url.toHttpUrl(), permits, period)
