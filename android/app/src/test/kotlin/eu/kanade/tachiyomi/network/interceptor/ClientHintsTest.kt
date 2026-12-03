package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * `cf_clearance` is bound to UA + IP, but Chromium also sends `Sec-CH-UA*`
 * client hints that must AGREE with that UA. A Windows UA paired with
 * `Sec-CH-UA-Platform: Android` is a contradiction Cloudflare cross-checks, so
 * the hidden solver has to derive every hint from the string it spoofs.
 */
class ClientHintsTest {
    @Test
    fun windowsDesktop() {
        val hints = clientHintsFor(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
        )!!
        assertEquals("Windows", hints.platform)
        assertEquals("10.0.0", hints.platformVersion)
        assertFalse(hints.mobile)
        assertEquals("x86", hints.architecture)
        assertEquals(64, hints.bitness)
        assertEquals("126", hints.majorVersion)
        assertEquals("126.0.0.0", hints.fullVersion)
        assertEquals("", hints.model)
    }

    @Test
    fun androidMobile() {
        val hints = clientHintsFor(
            "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36",
        )!!
        assertEquals("Android", hints.platform)
        assertEquals("10", hints.platformVersion)
        assertTrue(hints.mobile)
        assertEquals("K", hints.model)
        assertEquals("131", hints.majorVersion)
    }

    @Test
    fun macDesktop() {
        val hints = clientHintsFor(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
        )!!
        assertEquals("macOS", hints.platform)
        assertEquals("10.15.7", hints.platformVersion)
        assertFalse(hints.mobile)
    }

    @Test
    fun linuxDesktop() {
        val hints = clientHintsFor(
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
        )!!
        assertEquals("Linux", hints.platform)
        assertFalse(hints.mobile)
    }

    @Test
    fun nonChromeReturnsNull() {
        // No Chrome token means no client-hint set to rewrite; half-filled
        // metadata would be worse than leaving WebView's own hints alone.
        assertNull(
            clientHintsFor(
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) " +
                    "Gecko/20100101 Firefox/128.0",
            ),
        )
    }
}
