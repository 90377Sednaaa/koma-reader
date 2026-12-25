package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OAuthCallbackDeepLinkTest {
    @Test
    fun acceptsMalAndAniListCallbacks() {
        assertEquals(
            "koma://mal?code=abc123",
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "koma",
                host = "mal",
                rawUri = "koma://mal?code=abc123",
            ),
        )
        assertEquals(
            "koma://anilist#access_token=tok",
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "KOMA",
                host = "ANILIST",
                rawUri = "  koma://anilist#access_token=tok  ",
            ),
        )
    }

    @Test
    fun rejectsUnknownSchemeHostOrWhitespace() {
        assertNull(
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "https",
                host = "mal",
                rawUri = "https://mal?code=abc",
            ),
        )
        assertNull(
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "koma",
                host = "widget",
                rawUri = "koma://widget/updates/1",
            ),
        )
        assertNull(
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "koma",
                host = "mal",
                rawUri = "koma://mal?code=bad space",
            ),
        )
        assertNull(
            OAuthCallbackDeepLink.extractCallbackUrl(
                scheme = "koma",
                host = "mal",
                rawUri = "   ",
            ),
        )
    }
}
