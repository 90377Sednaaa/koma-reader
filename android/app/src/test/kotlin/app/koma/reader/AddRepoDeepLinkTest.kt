package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AddRepoDeepLinkTest {
    @Test
    fun acceptsTachiyomiAndMihonHttpsAndHttpLinks() {
        assertEquals(
            "https://example.com/repo/index.pb",
            AddRepoDeepLink.extractUrl(
                scheme = "tachiyomi",
                host = "add-repo",
                urlParam = "https://example.com/repo/index.pb",
            ),
        )
        assertEquals(
            "http://example.com/index.min.json",
            AddRepoDeepLink.extractUrl(
                scheme = "mihon",
                host = "add-repo",
                urlParam = "  http://example.com/index.min.json  ",
            ),
        )
    }

    @Test
    fun acceptsCaseInsensitiveSchemesAndHost() {
        assertEquals(
            "HTTPS://Example.COM/Org/Repo/index.pb",
            AddRepoDeepLink.extractUrl(
                scheme = "TACHIYOMI",
                host = "ADD-REPO",
                urlParam = "HTTPS://Example.COM/Org/Repo/index.pb",
            ),
        )
    }

    @Test
    fun rejectsUnknownSchemeOrHost() {
        assertNull(
            AddRepoDeepLink.extractUrl(
                scheme = "https",
                host = "add-repo",
                urlParam = "https://example.com/index.pb",
            ),
        )
        assertNull(
            AddRepoDeepLink.extractUrl(
                scheme = "tachiyomi",
                host = "other-action",
                urlParam = "https://example.com/index.pb",
            ),
        )
    }

    @Test
    fun rejectsDangerousOrMalformedUrlParams() {
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", null))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "   "))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "javascript:alert(1)"))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "intent://scan/#Intent;end"))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "file:///sdcard/index.json"))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "https://"))
        assertNull(AddRepoDeepLink.extractUrl("tachiyomi", "add-repo", "https://example.com/bad path"))
    }
}
