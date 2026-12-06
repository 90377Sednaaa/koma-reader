package app.koma.reader

import java.net.URI

/**
 * Pure parser for `tachiyomi://add-repo?url=...` and `mihon://add-repo?url=...`
 * deep links.
 *
 * Kept free of Android framework types so it can be verified directly under
 * `:app:testDebugUnitTest`.
 */
object AddRepoDeepLink {
    /**
     * Validates the link envelope ([scheme], [host]) and extracts a safe
     * absolute `http(s)` repository URL from [urlParam], or returns null.
     *
     * Only absolute `http(s)` URLs with a real host and no embedded whitespace
     * leave Kotlin, so untrusted `javascript:`, `intent:`, or `file:` payloads
     * never cross the platform channel.
     */
    fun extractUrl(
        scheme: String?,
        host: String?,
        urlParam: String?,
    ): String? {
        if (!scheme.equals("tachiyomi", ignoreCase = true) &&
            !scheme.equals("mihon", ignoreCase = true)
        ) {
            return null
        }
        if (!host.equals("add-repo", ignoreCase = true)) {
            return null
        }
        val trimmed = urlParam?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
        val parsed = try {
            URI(trimmed)
        } catch (_: Exception) {
            return null
        }
        val targetScheme = parsed.scheme
        if (!targetScheme.equals("https", ignoreCase = true) &&
            !targetScheme.equals("http", ignoreCase = true)
        ) {
            return null
        }
        if (parsed.host.isNullOrBlank()) return null
        return trimmed
    }
}
