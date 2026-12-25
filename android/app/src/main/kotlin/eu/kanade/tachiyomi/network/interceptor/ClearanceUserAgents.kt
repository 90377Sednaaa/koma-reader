package eu.kanade.tachiyomi.network.interceptor

import android.content.Context
import android.content.SharedPreferences
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.URI

/**
 * Pairs each host (and its top private domain) `cf_clearance` value with the
 * User-Agent that minted it.
 *
 * Cloudflare issues apex-scoped `cf_clearance` cookies (`.example.com`) that
 * Android's `CookieManager` sends to `www.`, `api.`, and `cdn.` subdomains.
 * Recording and looking up under both the exact host and OkHttp's PSL-aware
 * `topPrivateDomain()` prevents subdomain requests from replaying a mismatched
 * UA and ping-pong invalidating the clearance.
 */
object ClearanceUserAgents {
    private const val PREFS = "cloudflare_clearance_ua"
    private const val KEY_PREFIX = "ua:"
    private const val MAX_RECORDS = 64

    /** Clearance values are base64-ish; `\n` cannot appear in either half. */
    private const val SEPARATOR = '\n'

    @Volatile
    private var prefs: SharedPreferences? = null

    /** Called from [eu.kanade.tachiyomi.network.NetworkHelper.attachContext]. */
    fun attach(context: Context) {
        if (prefs == null) {
            prefs = context.applicationContext
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        }
    }

    /**
     * True when a UA was recorded for [url]'s host or top private domain.
     */
    fun hasRecord(url: String): Boolean = hasRecordForHost(hostOf(url))

    fun hasRecordForHost(host: String): Boolean {
        if (host.isEmpty()) return false
        val store = prefs ?: return false
        if (store.contains(KEY_PREFIX + host)) return true
        val apex = apexOfHost(host)
        return apex != null && apex != host && store.contains(KEY_PREFIX + apex)
    }

    /** The recorded UA for [url], only while [clearance] is the stored one. */
    fun get(url: String, clearance: String?): String? =
        getForHost(hostOf(url), clearance)

    fun getForHost(host: String, clearance: String?): String? {
        if (host.isEmpty() || clearance.isNullOrBlank()) return null
        val store = prefs ?: return null
        parseMatchingUa(store.getString(KEY_PREFIX + host, null), clearance)?.let { return it }
        val apex = apexOfHost(host)
        if (apex != null && apex != host) {
            parseMatchingUa(store.getString(KEY_PREFIX + apex, null), clearance)?.let { return it }
        }
        return null
    }

    private fun parseMatchingUa(raw: String?, clearance: String): String? {
        if (raw == null) return null
        val sep = raw.indexOf(SEPARATOR)
        if (sep <= 0) return null
        val storedClearance = raw.substring(0, sep)
        val userAgent = raw.substring(sep + 1)
        if (userAgent.isBlank() || storedClearance != clearance) return null
        return userAgent
    }

    fun put(url: String, clearance: String, userAgent: String) =
        putForHost(hostOf(url), clearance, userAgent)

    fun putForHost(host: String, clearance: String, userAgent: String) {
        if (host.isEmpty() || clearance.isBlank() || userAgent.isBlank()) return
        val store = prefs ?: return
        val editor = store.edit()
        val all = store.all
        if (all.size >= MAX_RECORDS) {
            var toRemove = all.size - MAX_RECORDS + 2
            for (k in all.keys) {
                if (toRemove <= 0) break
                if (k.startsWith(KEY_PREFIX)) {
                    editor.remove(k)
                    toRemove--
                }
            }
        }
        val payload = "$clearance$SEPARATOR$userAgent"
        editor.putString(KEY_PREFIX + host, payload)
        val apex = apexOfHost(host)
        if (apex != null && apex != host) {
            editor.putString(KEY_PREFIX + apex, payload)
        }
        editor.apply()
    }

    fun remove(url: String) = removeForHost(hostOf(url))

    fun removeForHost(host: String) {
        if (host.isEmpty()) return
        val editor = prefs?.edit() ?: return
        editor.remove(KEY_PREFIX + host)
        val apex = apexOfHost(host)
        if (apex != null && apex != host) {
            editor.remove(KEY_PREFIX + apex)
        }
        editor.apply()
    }

    fun clear() {
        prefs?.edit()?.clear()?.apply()
    }

    /** Extracts `cf_clearance` from a `Cookie` header, if present. */
    fun clearanceFromCookieHeader(cookie: String): String? {
        if (cookie.isEmpty()) return null
        return cookie.split(';')
            .map { it.trim() }
            .firstOrNull { it.startsWith("cf_clearance=", ignoreCase = true) }
            ?.substringAfter('=')
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
    }

    internal fun hostOf(url: String): String =
        url.toHttpUrlOrNull()?.host?.lowercase()
            ?: runCatching { URI(url).host.orEmpty().lowercase() }.getOrElse { "" }

    private val TWO_LEVEL_PUBLIC_SUFFIXES = setOf(
        "co.uk", "org.uk", "ac.uk", "gov.uk",
        "com.br", "net.br", "org.br",
        "co.jp", "ne.jp", "or.jp",
        "com.au", "net.au", "org.au",
        "co.kr", "or.kr",
        "com.mx", "com.tr", "com.cn", "com.tw", "com.hk",
        "co.id", "co.in", "co.nz", "co.za", "com.ar", "com.sg",
    )

    /** Resolves the PSL-aware top private domain (e.g. `example.co.uk` for
     *  `api.example.co.uk`) using OkHttp's Public Suffix List with a pure-Kotlin
     *  multi-label suffix fallback when Android's asset loader is absent. */
    internal fun apexOfHost(host: String): String? {
        if (host.isEmpty()) return null
        val fromPsl = try {
            "https://$host/".toHttpUrlOrNull()?.topPrivateDomain()?.lowercase()
        } catch (_: Throwable) {
            null
        }
        if (!fromPsl.isNullOrEmpty()) return fromPsl
        val parts = host.lowercase().split('.').filter { it.isNotEmpty() }
        if (parts.size < 2) return null
        val lastTwo = "${parts[parts.size - 2]}.${parts[parts.size - 1]}"
        if (parts.size >= 3 && lastTwo in TWO_LEVEL_PUBLIC_SUFFIXES) {
            return "${parts[parts.size - 3]}.$lastTwo"
        }
        return lastTwo
    }
}
