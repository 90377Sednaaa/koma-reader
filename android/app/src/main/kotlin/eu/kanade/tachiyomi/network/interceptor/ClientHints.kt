package eu.kanade.tachiyomi.network.interceptor

/**
 * The `Sec-CH-UA*` values that must AGREE with a spoofed User-Agent.
 *
 * `cf_clearance` is bound to UA + IP, so the hidden solver has to send the
 * extension's exact UA. Chromium then still advertises its own client hints -
 * `Sec-CH-UA-Platform: "Android"` next to a `Windows NT 10.0` UA - and
 * Cloudflare cross-checks them. Rewriting only the brand list (what the solver
 * used to do) left the platform, mobile flag, model and architecture lying, so
 * the challenge never cleared.
 *
 * Pure Kotlin on purpose (no `android.*`), so the parsing is unit-testable on
 * the JVM without Robolectric.
 */
data class ClientHints(
    val platform: String,
    val platformVersion: String,
    val mobile: Boolean,
    val model: String,
    val architecture: String,
    val bitness: Int,
    val majorVersion: String,
    val fullVersion: String,
)

private val CHROME_TOKEN = Regex("""Chrome/(\d+)((?:\.[\d]+)*)""")
private val FIRST_PAREN_SEGMENT = Regex("""\(([^)]*)\)""")
private val WINDOWS_NT = Regex("""Windows NT\s+([\d.]+)""")
private val ANDROID_VERSION = Regex("""Android\s+([\d.]+)(?:\s*;\s*([^;)]+))?""")
private val MAC_OS_VERSION = Regex("""Mac OS X\s+([\d_]+)""")

/**
 * Derives the client-hint set from [userAgent], or null when the UA carries no
 * `Chrome/<n>` token (Firefox, a custom string). Null means "do not touch the
 * metadata": a half-filled set would contradict itself even more than
 * WebView's own values.
 */
fun clientHintsFor(userAgent: String): ClientHints? {
    val chrome = CHROME_TOKEN.find(userAgent) ?: return null
    val majorVersion = chrome.groupValues[1]
    val fullVersion = majorVersion + chrome.groupValues[2].ifEmpty { ".0.0.0" }
    val segment = FIRST_PAREN_SEGMENT.find(userAgent)?.groupValues?.get(1).orEmpty()
    val platform = platformOf(segment)

    return ClientHints(
        platform = platform.name,
        platformVersion = platform.version,
        mobile = userAgent.contains(" Mobile"),
        model = platform.model,
        architecture = platform.architecture,
        bitness = platform.bitness,
        majorVersion = majorVersion,
        fullVersion = fullVersion,
    )
}

private class Platform(
    val name: String,
    val version: String,
    val model: String,
    val architecture: String,
    val bitness: Int,
)

private fun platformOf(segment: String): Platform {
    WINDOWS_NT.find(segment)?.let { match ->
        val is64 = segment.contains("Win64") ||
            segment.contains("x64") ||
            segment.contains("WOW64") ||
            segment.contains("AMD64")
        return Platform(
            name = "Windows",
            version = padVersion(match.groupValues[1]),
            model = "",
            architecture = "x86",
            bitness = if (is64) 64 else 32,
        )
    }

    ANDROID_VERSION.find(segment)?.let { match ->
        // Chrome reports an empty architecture/bitness on Android; the model is
        // the device token the UA carries between the version and the next ';'.
        val model = match.groupValues[2].substringBefore(" Build/").trim()
        return Platform(
            name = "Android",
            version = match.groupValues[1],
            model = model,
            architecture = "",
            bitness = 0,
        )
    }

    MAC_OS_VERSION.find(segment)?.let { match ->
        val arm = segment.contains("ARM", ignoreCase = true) ||
            segment.contains("aarch64", ignoreCase = true)
        return Platform(
            name = "macOS",
            version = match.groupValues[1].replace('_', '.'),
            model = "",
            architecture = if (arm) "arm" else "x86",
            bitness = 64,
        )
    }

    if (segment.contains("Linux")) {
        val isArm = segment.contains("aarch64", ignoreCase = true) ||
            segment.contains("arm64", ignoreCase = true) ||
            segment.contains("armv", ignoreCase = true)
        val is64 = segment.contains("x86_64") ||
            segment.contains("x86-64") ||
            segment.contains("aarch64", ignoreCase = true) ||
            segment.contains("arm64", ignoreCase = true)
        return Platform(
            name = "Linux",
            version = "",
            model = "",
            architecture = if (isArm) "arm" else "x86",
            bitness = if (is64) 64 else 32,
        )
    }

    // Unknown platform: leave the platform hints alone, still report the
    // version-derived brand metadata.
    return Platform("", "", "", "", 0)
}

/** `"10.0"` -> `"10.0.0"`: Chromium always sends three components. */
private fun padVersion(raw: String): String {
    val parts = raw.split('.').filter { it.isNotEmpty() }.toMutableList()
    while (parts.size < 3) parts.add("0")
    return parts.take(3).joinToString(".")
}
