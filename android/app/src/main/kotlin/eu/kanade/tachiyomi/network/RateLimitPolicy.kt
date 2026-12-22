package eu.kanade.tachiyomi.network

internal const val IMAGE_RATE_LIMIT_INTERVAL_MS: Long = 35L
internal const val DEFAULT_RATE_LIMIT_INTERVAL_MS: Long = 150L

private val IMAGE_EXTENSIONS = arrayOf(
    ".jpg",
    ".jpeg",
    ".png",
    ".webp",
    ".avif",
    ".gif",
    ".jxl",
)

/**
 * Pure-JVM per-host pacing policy: relaxes CDN image fetches to 35 ms while
 * keeping HTML/API scrapes conservatively paced at 150 ms.
 */
internal fun rateLimitIntervalMs(urlPath: String, acceptHeader: String?): Long {
    if (acceptHeader != null && acceptHeader.startsWith("image/", ignoreCase = true)) {
        return IMAGE_RATE_LIMIT_INTERVAL_MS
    }
    val lower = urlPath.lowercase()
    for (ext in IMAGE_EXTENSIONS) {
        if (lower.endsWith(ext)) {
            return IMAGE_RATE_LIMIT_INTERVAL_MS
        }
    }
    return DEFAULT_RATE_LIMIT_INTERVAL_MS
}
