package app.koma.reader

/**
 * Pure validator for OAuth redirect deep links (`koma://mal?...` and
 * `koma://anilist#...`).
 *
 * Kept free of Android framework types so it can be verified directly under
 * `:app:testDebugUnitTest`.
 */
object OAuthCallbackDeepLink {
    private val allowedHosts = setOf("mal", "anilist")

    /**
     * Validates that the intent URI uses the `koma://` scheme with a known
     * tracker OAuth host (`mal` or `anilist`) and contains no embedded
     * whitespace, returning the trimmed URI string or null.
     */
    fun extractCallbackUrl(
        scheme: String?,
        host: String?,
        rawUri: String?,
    ): String? {
        if (!scheme.equals("koma", ignoreCase = true)) return null
        val normalizedHost = host?.trim()?.lowercase() ?: return null
        if (normalizedHost !in allowedHosts) return null
        val trimmed = rawUri?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
        return trimmed
    }
}
