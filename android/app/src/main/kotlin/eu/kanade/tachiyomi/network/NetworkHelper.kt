package eu.kanade.tachiyomi.network

import android.content.Context
import android.os.SystemClock
import android.webkit.CookieManager
import eu.kanade.tachiyomi.network.interceptor.ClearanceUserAgentInterceptor
import eu.kanade.tachiyomi.network.interceptor.ClearanceUserAgents
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.CloudflareSolver
import eu.kanade.tachiyomi.network.interceptor.MangaDexUserAgentInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.Cache
import okhttp3.ConnectionPool
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.File
import java.io.InterruptedIOException
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class NetworkHelper {

    /**
     * Application context attached by the host (MihonExtensionManager init) so
     * [client] can own a bounded disk cache without changing the parameterless
     * [INSTANCE] singleton contract relied on by Injekt and the extensions.
     */
    @Volatile
    private var appContext: Context? = null

    /** Bounded OkHttp response cache; created once when [client] is first built. */
    @Volatile
    private var httpCache: Cache? = null

    /** Runtime-switchable DNS-over-HTTPS resolver shared by [client]. */
    private val dohDns = SwitchableDohDns()

    /** Guards one-time init so hot image fetches never lock prefs or race DoH. */
    private val contextAttached = AtomicBoolean(false)

    /** Must be called before the [client] is first accessed (see manager init). */
    fun attachContext(context: Context) {
        if (!contextAttached.compareAndSet(false, true)) return
        val app = context.applicationContext
        appContext = app
        CloudflareSolver.attach(context)
        ClearanceUserAgents.attach(context)
        try {
            val prefs = app.getSharedPreferences(NETWORK_PREFS, Context.MODE_PRIVATE)
            dohDns.setProvider(DohProvider.fromId(prefs.getString(KEY_DOH_PROVIDER, null)))
        } catch (_: Throwable) {
            // Best-effort: fall back to system DNS if prefs cannot be opened.
        }
    }

    fun getDohProvider(): String = dohDns.provider.id

    fun setDohProvider(providerId: String?): String {
        val resolved = DohProvider.fromId(providerId)
        dohDns.setProvider(resolved)
        try {
            appContext?.getSharedPreferences(NETWORK_PREFS, Context.MODE_PRIVATE)
                ?.edit()
                ?.putString(KEY_DOH_PROVIDER, resolved.id)
                ?.apply()
        } catch (_: Throwable) {
            // Memory governs this session.
        }
        return resolved.id
    }

    val cookieManager: CookieManager by lazy {
        CookieManager.getInstance().apply {
            setAcceptCookie(true)
        }
    }

    /** Mihon-compatible cookie jar exposed for login/session extensions. */
    val cookieJar: AndroidCookieJar by lazy { AndroidCookieJar(cookieManager) }

    val defaultUserAgent: String = DEFAULT_USER_AGENT

    /** Mihon-compatible UA accessor used by `extensions-lib` 1.5/1.6 extensions. */
    fun defaultUserAgentProvider(): String = defaultUserAgent

    /**
     * Compatibility alias for older Keiyoushi/Tachiyomi extensions that access
     * `network.cloudflareClient` directly instead of `network.client`.
     */
    val cloudflareClient: OkHttpClient
        get() = client

    val client: OkHttpClient by lazy {
        if (httpCache == null) {
            httpCache = appContext?.let { app ->
                try {
                    Cache(File(app.cacheDir, "http-cache"), 32L * 1024 * 1024)
                } catch (_: Throwable) {
                    null
                }
            }
        }
        val dispatcher = Dispatcher().apply {
            maxRequests = 64
            maxRequestsPerHost = 12
        }
        val builder = OkHttpClient.Builder()
            .dns(dohDns)
            .cookieJar(cookieJar)
            .dispatcher(dispatcher)
            .connectionPool(ConnectionPool(16, 5, TimeUnit.MINUTES))
            .connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .callTimeout(60, TimeUnit.SECONDS)
            .addInterceptor(UncaughtExceptionInterceptor())
            .addInterceptor(UserAgentInterceptor(defaultUserAgent))
            .addInterceptor(MangaDexUserAgentInterceptor())
            // Must run before CloudflareInterceptor: the solver reads the UA
            // from the request it is handed, and a clearance is only valid for
            // the UA that minted it.
            .addInterceptor(ClearanceUserAgentInterceptor())
            .addInterceptor(CloudflareInterceptor())
            // Deliberately omit a host-level CompressionInterceptor here (matching
            // upstream Mihon): an application interceptor added on the base client
            // runs BEFORE extension-appended interceptors and pre-populates
            // `Accept-Encoding`, which disables transparent decompression for any
            // sub-request or body peek inside an extension interceptor (and causes
            // extension-owned CompressionInterceptors to skip decoding). OkHttp's
            // BridgeInterceptor handles gzip transparently after all application
            // interceptors, while `okhttp-brotli` and `okhttp-zstd` remain on the
            // classpath for extensions that register CompressionInterceptor last.
            // Network interceptor so OkHttp disk-cache hits return immediately
            // without paying the per-host 150ms sleep.
            .addNetworkInterceptor(RateLimitInterceptor())
        // GET()/POST() set a 10-minute CacheControl; without a Cache attached
        // those directives are ignored, so no response is ever stored.
        httpCache?.let { builder.cache(it) }
        builder.build()
    }

    /** Evicts everything OkHttp stored through the 10-minute CacheControl. */
    fun clearHttpCache() {
        try {
            httpCache?.evictAll()
        } catch (_: Throwable) {
            // A broken cache directory must not fail the clear-cache call.
        }
    }

    /** Total bytes currently occupied by OkHttp's disk cache directory. */
    fun httpCacheSizeBytes(): Long {
        val dir = appContext?.let { File(it.cacheDir, "http-cache") } ?: return 0L
        if (!dir.exists()) return 0L
        return try {
            dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
        } catch (_: Throwable) {
            0L
        }
    }

    companion object {
        private const val NETWORK_PREFS = "koma_network_prefs"
        private const val KEY_DOH_PROVIDER = "doh_provider"
        const val DEFAULT_USER_AGENT =
            "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
        val INSTANCE: NetworkHelper by lazy { NetworkHelper() }
    }
}

class AndroidCookieJar(private val manager: CookieManager) : CookieJar {
    private val flushLock = Any()
    private val flushExecutor = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "koma-cookie-flush").apply { isDaemon = true }
    }
    private var pendingFlush: ScheduledFuture<*>? = null

    private fun scheduleDebouncedFlush() {
        synchronized(flushLock) {
            pendingFlush?.cancel(false)
            pendingFlush = flushExecutor.schedule(
                {
                    try {
                        manager.flush()
                    } catch (_: Throwable) {
                        // Best-effort persistence when Chromium cookie DB is unavailable.
                    }
                },
                2L,
                TimeUnit.SECONDS,
            )
        }
    }

    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (cookies.isEmpty()) return
        val urlString = url.toString()
        try {
            for (cookie in cookies) {
                manager.setCookie(urlString, cookie.toString())
            }
            scheduleDebouncedFlush()
        } catch (_: Throwable) {
            // Guard against transient WebView/CookieManager crashes during OS updates.
        }
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> = get(url)

    /** Mihon-compatible cookie read helper. */
    fun get(url: HttpUrl): List<Cookie> {
        val rawCookieHeader = try {
            manager.getCookie(url.toString())
        } catch (_: Throwable) {
            null
        } ?: return emptyList()
        return rawCookieHeader.split(";").mapNotNull { raw ->
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) null else Cookie.parse(url, trimmed)
        }
    }

    /** Mihon-compatible cookie removal helper for logout/session reset. */
    fun remove(url: HttpUrl, cookieNames: List<String>? = null, maxAge: Int = -1): Int {
        val urlString = url.toString()
        val cookies = get(url)
        var removed = 0
        try {
            for (cookie in cookies) {
                if (cookieNames == null || cookieNames.contains(cookie.name)) {
                    manager.setCookie(
                        urlString,
                        "${cookie.name}=; Max-Age=$maxAge; Path=/",
                    )
                    removed++
                }
            }
            if (removed > 0) scheduleDebouncedFlush()
        } catch (_: Throwable) {}
        return removed
    }

    /** Mihon-compatible clear-all helper. */
    fun removeAll() {
        try {
            manager.removeAllCookies(null)
            scheduleDebouncedFlush()
        } catch (_: Throwable) {}
    }
}

/**
 * Conservative per-host rate limiter: enforces a minimum gap (>=150ms scrapes,
 * >=35ms images) between requests to the same host. The wait is computed under
 * a short lock and the sleep runs OUTSIDE that lock. Canceled calls release
 * their reserved future slot so subsequent fetches aren't delayed.
 */
private class RateLimitInterceptor : Interceptor {
    private val lock = Any()
    private val lastRequest = object : LinkedHashMap<String, Long>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?): Boolean {
            return size > 256
        }
    }

    override fun intercept(chain: Interceptor.Chain): Response {
        val call = chain.call()
        if (call.isCanceled()) {
            throw InterruptedIOException("Canceled before rate-limit wait")
        }
        val request = chain.request()
        if (request.header("Cache-Control")?.contains("only-if-cached") == true) {
            return chain.proceed(request)
        }
        val host = request.url.host
        val intervalMs = rateLimitIntervalMs(request.url.encodedPath, request.header("Accept"))
        val previousSlot: Long
        val reservedSlot: Long
        val waitMs = synchronized(lock) {
            val now = SystemClock.elapsedRealtime()
            val last = lastRequest[host] ?: 0L
            previousSlot = last
            val wait = (intervalMs - (now - last)).coerceAtLeast(0L)
            reservedSlot = now + wait
            lastRequest[host] = reservedSlot
            wait
        }
        if (waitMs > 0) {
            try {
                Thread.sleep(waitMs)
            } catch (e: InterruptedException) {
                rollbackSlot(host, reservedSlot, previousSlot)
                Thread.currentThread().interrupt()
                throw InterruptedIOException("Rate-limit sleep interrupted").apply { initCause(e) }
            }
            if (call.isCanceled()) {
                rollbackSlot(host, reservedSlot, previousSlot)
                throw InterruptedIOException("Canceled during rate-limit wait")
            }
        }
        return chain.proceed(request)
    }

    private fun rollbackSlot(host: String, reservedSlot: Long, previousSlot: Long) {
        synchronized(lock) {
            if (lastRequest[host] == reservedSlot) {
                if (previousSlot == 0L) {
                    lastRequest.remove(host)
                } else {
                    lastRequest[host] = previousSlot
                }
            }
        }
    }
}
