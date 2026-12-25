package app.koma.reader.mihon

import android.os.SystemClock

/**
 * Thread-safe, bounded access-ordered LRU cache for resolved page image URLs
 * with per-entry expiration so expiring signed CDN links are refreshed
 * automatically instead of sticking until process death.
 */
internal class TimedUrlCache(
    private val maxSize: Int = 512,
    private val ttlMs: Long = DEFAULT_TTL_MS,
    private val clockMs: () -> Long = SystemClock::elapsedRealtime,
) {
    private data class Entry(val url: String, val storedAtMs: Long)

    private val map = object : LinkedHashMap<String, Entry>(maxSize, 0.75f, true) {
        override fun removeEldestEntry(
            eldest: MutableMap.MutableEntry<String, Entry>?
        ): Boolean = size > maxSize
    }

    @Synchronized
    operator fun get(key: String): String? {
        val entry = map[key] ?: return null
        if (clockMs() - entry.storedAtMs > ttlMs) {
            map.remove(key)
            return null
        }
        return entry.url
    }

    @Synchronized
    operator fun set(key: String, url: String) {
        map[key] = Entry(url = url, storedAtMs = clockMs())
    }

    @Synchronized
    fun evict(key: String) {
        map.remove(key)
    }

    @Synchronized
    fun evictByPrefix(prefix: String) {
        map.keys.removeIf { it.startsWith(prefix) }
    }

    @Synchronized
    fun clear() {
        map.clear()
    }

    companion object {
        const val DEFAULT_TTL_MS: Long = 2L * 60L * 60L * 1000L
    }
}
