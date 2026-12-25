package eu.kanade.tachiyomi.source.online

import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import okhttp3.Response
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element

abstract class ParsedHttpSource : HttpSource() {
    // Popular
    protected open fun popularMangaSelector(): String = throw UnsupportedOperationException()
    protected open fun popularMangaFromElement(element: Element): SManga = throw UnsupportedOperationException()
    protected open fun popularMangaNextPageSelector(): String? = null

    override fun popularMangaParse(response: Response): MangasPage {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        val mangas = document.select(popularMangaSelector()).map { popularMangaFromElement(it) }
        val hasNextPage = popularMangaNextPageSelector()?.let { selector ->
            document.selectFirst(selector) != null
        } ?: false
        return MangasPage(mangas, hasNextPage)
    }

    // Search
    protected open fun searchMangaSelector(): String = throw UnsupportedOperationException()
    protected open fun searchMangaFromElement(element: Element): SManga = throw UnsupportedOperationException()
    protected open fun searchMangaNextPageSelector(): String? = null

    override fun searchMangaParse(response: Response): MangasPage {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        val mangas = document.select(searchMangaSelector()).map { searchMangaFromElement(it) }
        val hasNextPage = searchMangaNextPageSelector()?.let { selector ->
            document.selectFirst(selector) != null
        } ?: false
        return MangasPage(mangas, hasNextPage)
    }

    // Latest
    protected open fun latestUpdatesSelector(): String = throw UnsupportedOperationException()
    protected open fun latestUpdatesFromElement(element: Element): SManga = throw UnsupportedOperationException()
    protected open fun latestUpdatesNextPageSelector(): String? = null

    override fun latestUpdatesParse(response: Response): MangasPage {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        val mangas = document.select(latestUpdatesSelector()).map { latestUpdatesFromElement(it) }
        val hasNextPage = latestUpdatesNextPageSelector()?.let { selector ->
            document.selectFirst(selector) != null
        } ?: false
        return MangasPage(mangas, hasNextPage)
    }

    // Details
    protected open fun mangaDetailsParse(document: Document): SManga = throw UnsupportedOperationException()
    override fun mangaDetailsParse(response: Response): SManga {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        return mangaDetailsParse(document)
    }

    // Chapters
    protected open fun chapterListSelector(): String = throw UnsupportedOperationException()
    protected open fun chapterFromElement(element: Element): SChapter = throw UnsupportedOperationException()
    override fun chapterListParse(response: Response): List<SChapter> {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        return document.select(chapterListSelector()).map { chapterFromElement(it) }
    }

    // Pages
    protected open fun pageListParse(document: Document): List<Page> = throw UnsupportedOperationException()
    override fun pageListParse(response: Response): List<Page> {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        return pageListParse(document)
    }

    protected open fun imageUrlParse(document: Document): String = throw UnsupportedOperationException()
    override fun imageUrlParse(response: Response): String {
        val document = Jsoup.parse(response.use { it.body.string() }, response.request.url.toString())
        return imageUrlParse(document)
    }
}
