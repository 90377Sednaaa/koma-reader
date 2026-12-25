package eu.kanade.tachiyomi.network

import eu.kanade.tachiyomi.AppInfo
import eu.kanade.tachiyomi.network.interceptor.ClearanceUserAgents
import eu.kanade.tachiyomi.network.interceptor.clientHintsFor
import eu.kanade.tachiyomi.network.interceptor.rateLimit
import eu.kanade.tachiyomi.network.interceptor.rateLimitHost
import eu.kanade.tachiyomi.source.UnmeteredSource
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.UpdateStrategy
import eu.kanade.tachiyomi.source.online.ParsedHttpSource
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class MihonCompatShimsTest {

    private class SampleParsedSource : ParsedHttpSource(), UnmeteredSource {
        override val name: String = "INSPECTOR_I"
        override val baseUrl: String = "https://example.test"
        override val lang: String = "en"

        fun computeId(): Long = generateId(name, lang, versionId)

        // Verifies protected override hooks match upstream ParsedHttpSource visibility.
        override fun popularMangaRequest(page: Int): Request = GET(baseUrl)
        override fun popularMangaSelector(): String = ".item"
        override fun popularMangaFromElement(element: Element): SManga = SManga.create()
        override fun mangaDetailsParse(document: Document): SManga = SManga.create()
        override fun chapterListSelector(): String = ".ch"
        override fun chapterFromElement(element: Element): SChapter = SChapter.create()
        override fun pageListParse(document: Document) = emptyList<eu.kanade.tachiyomi.source.model.Page>()
        override fun imageUrlParse(document: Document): String = ""
    }

    @Test
    fun generateIdIsStableAcrossTurkishLocale() {
        val original = Locale.getDefault()
        try {
            Locale.setDefault(Locale.US)
            val usId = SampleParsedSource().computeId()

            Locale.setDefault(Locale("tr", "TR"))
            val trId = SampleParsedSource().computeId()

            assertEquals(usId, trId)
        } finally {
            Locale.setDefault(original)
        }
    }

    @Test
    fun specificHostRateLimitAndDefaultsLinkCleanly() {
        val client = OkHttpClient.Builder()
            .rateLimit(5)
            .rateLimitHost("https://api.example.test", 3)
            .build()
        assertTrue(client.interceptors.size >= 2)
    }

    @Test
    fun clearanceApexHandlesSubdomainsAndPublicSuffixes() {
        assertEquals("example.com", ClearanceUserAgents.apexOfHost("api.example.com"))
        assertEquals("example.co.uk", ClearanceUserAgents.apexOfHost("cdn.example.co.uk"))
    }

    @Test
    fun clientHintsDetectsLinuxArmArchitecture() {
        val hints = clientHintsFor(
            "Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        )
        assertNotNull(hints)
        assertEquals("arm", hints!!.architecture)
        assertEquals(64, hints.bitness)
    }

    @Test
    fun modelsAndAppInfoPreserveShimContracts() {
        assertTrue(AppInfo.getSupportedImageMimeTypes().contains("image/webp"))

        val srcManga = SManga.create().apply {
            update_strategy = UpdateStrategy.ONLY_FETCH_ONCE
            memo = JsonObject(mapOf("token" to JsonPrimitive("abc")))
        }
        val dstManga = SManga.create()
        dstManga.copyFrom(srcManga)
        assertEquals(UpdateStrategy.ONLY_FETCH_ONCE, dstManga.update_strategy)
        assertEquals(srcManga.memo, dstManga.memo)

        val srcCh = SChapter.create().apply {
            memo = JsonObject(mapOf("id" to JsonPrimitive("42")))
        }
        val dstCh = SChapter.create()
        dstCh.copyFrom(srcCh)
        assertEquals(srcCh.memo, dstCh.memo)

        val f1 = FilterList(Filter.Header("A"))
        val f2 = f1.copy()
        assertEquals(f1, f2)
    }
}
