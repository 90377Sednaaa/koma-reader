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
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.File
import java.io.InterruptedIOException
import java.util.concurrent.ConcurrentHashMap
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

    val defaultUserAgent =
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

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
        val builder = OkHttpClient.Builder()
            .dns(dohDns)
            .cookieJar(AndroidCookieJar(cookieManager))
            .connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .callTimeout(60, TimeUnit.SECONDS)
            .addInterceptor(UncaughtExceptionInterceptor())
            .addInterceptor(UserAgentInterceptor(defaultUserAgent))
            .addInterceptor(MangaDexUserAgentInterceptor())
            // Must run before CloudflareInterceptor: the solver reads the UA
            // from the request it is handed, and a clearance is only valid for
            // the UA that minted it.
            .addInterceptor(ClearanceUserAgentInterceptor())
            .addInterceptor(CloudflareInterceptor())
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
        val INSTANCE: NetworkHelper by lazy { NetworkHelper() }
    }
}

class AndroidCookieJar(private val manager: CookieManager) : CookieJar {
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        val urlString = url.toString()
        for (cookie in cookies) {
            manager.setCookie(urlString, cookie.toString())
        }
        // No manager.flush() here: it is a blocking disk sync that used to run
        // on every single response. Cookies are persisted by the system and via
        // the explicit flushCookies channel method.
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val rawCookieHeader = manager.getCookie(url.toString()) ?: return emptyList()
        return rawCookieHeader.split(";").mapNotNull { raw ->
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) null else Cookie.parse(url, trimmed)
        }
    }
}

/**
 * Conservative per-host rate limiter: enforces a minimum gap (>=150ms) between
 * requests to the same host. The wait is computed under a short lock and the
 * sleep runs OUTSIDE that lock, so no lock is held while a thread is blocked
 * and callers can never deadlock. The map is capped so it stays small.
 */
private class RateLimitInterceptor : Interceptor {
    private val lock = Any()
    private val lastRequest = ConcurrentHashMap<String, Long>()

    override fun intercept(chain: Interceptor.Chain): Response {
        if (chain.call().isCanceled()) {
            throw InterruptedIOException("Canceled before rate-limit wait")
        }
        val request = chain.request()
        if (request.header("Cache-Control")?.contains("only-if-cached") == true) {
            return chain.proceed(request)
        }
        val host = request.url.host
        val intervalMs = rateLimitIntervalMs(request.url.encodedPath, request.header("Accept"))
        val waitMs = synchronized(lock) {
            val now = SystemClock.elapsedRealtime()
            val last = lastRequest[host] ?: 0L
            val wait = (intervalMs - (now - last)).coerceAtLeast(0L)
            // Reserve the next allowed slot so concurrent calls don't bunch up.
            lastRequest[host] = now + wait
            if (lastRequest.size > 128) lastRequest.clear()
            wait
        }
        if (waitMs > 0) {
            try {
                Thread.sleep(waitMs)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                throw InterruptedIOException("Rate-limit sleep interrupted").apply { initCause(e) }
            }
            if (chain.call().isCanceled()) {
                throw InterruptedIOException("Canceled during rate-limit wait")
            }
        }
        return chain.proceed(chain.request())
    }
}
