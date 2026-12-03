package eu.kanade.tachiyomi.network.interceptor

import android.content.Context
import android.content.SharedPreferences
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.URI

/**
 * Pairs each host's `cf_clearance` value with the User-Agent that minted it.
 *
 * Cloudflare binds the clearance cookie to UA + IP. The headless solver can
 * spoof both the UA string and its `Sec-CH-UA` metadata, but the visible
 * Flutter WebView can only change the UA string (its client hints keep
 * advertising Android WebView), so a challenge solved by hand is bound to the
 * WebView's real UA. Recording the value + UA lets the OkHttp client and the
 * Dart image loader replay the SAME UA on later requests instead of sending
 * the extension's UA and getting challenged again.
 *
 * The clearance value is stored WITH the UA so a stale record (an expired or
 * rotated cookie) can never rewrite the UA forever: [get] only answers while
 * the jar still holds the recorded value.
 */
object ClearanceUserAgents {
    private const val PREFS = "cloudflare_clearance_ua"
    private const val KEY_PREFIX = "ua:"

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
     * True when a UA was recorded for [url]'s host. Cheap pre-check so a
     * request to an ordinary host never reads the cookie jar.
     */
    fun hasRecord(url: String): Boolean = hasRecordForHost(hostOf(url))

    fun hasRecordForHost(host: String): Boolean {
        if (host.isEmpty()) return false
        return prefs?.contains(KEY_PREFIX + host) == true
    }

    /** The recorded UA for [url], only while [clearance] is the stored one. */
    fun get(url: String, clearance: String?): String? =
        getForHost(hostOf(url), clearance)

    fun getForHost(host: String, clearance: String?): String? {
        if (host.isEmpty()) return null
        val raw = prefs?.getString(KEY_PREFIX + host, null) ?: return null
        val sep = raw.indexOf(SEPARATOR)
        if (sep <= 0) return null
        val storedClearance = raw.substring(0, sep)
        val userAgent = raw.substring(sep + 1)
        if (userAgent.isBlank()) return null
        if (clearance.isNullOrBlank() || storedClearance != clearance) return null
        return userAgent
    }

    fun put(url: String, clearance: String, userAgent: String) =
        putForHost(hostOf(url), clearance, userAgent)

    fun putForHost(host: String, clearance: String, userAgent: String) {
        if (host.isEmpty() || clearance.isBlank() || userAgent.isBlank()) return
        prefs?.edit()
            ?.putString(KEY_PREFIX + host, "$clearance$SEPARATOR$userAgent")
            ?.apply()
    }

    fun remove(url: String) = removeForHost(hostOf(url))

    fun removeForHost(host: String) {
        if (host.isEmpty()) return
        prefs?.edit()?.remove(KEY_PREFIX + host)?.apply()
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
}
