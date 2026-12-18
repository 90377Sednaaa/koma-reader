package eu.kanade.tachiyomi.source.online

import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.awaitSuccess
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.awaitSingle
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import kotlinx.coroutines.async
import kotlinx.coroutines.supervisorScope
import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import rx.Observable
import java.net.URI
import java.net.URISyntaxException
import java.security.MessageDigest

abstract class HttpSource : CatalogueSource {
    abstract val baseUrl: String

    open fun getHomeUrl(): String = baseUrl

    open val versionId: Int = 1

    val network: NetworkHelper by lazy { NetworkHelper.INSTANCE }
    open val client: OkHttpClient get() = network.client

    // Note: Do not rename or alter headers delegate; external extensions reflect into headers$delegate.
    open val headers: Headers by lazy { headersBuilder().build() }

    open fun headersBuilder(): Headers.Builder = Headers.Builder()
        .add("User-Agent", network.defaultUserAgent)

    private fun executeSuccess(request: Request): Response {
        val response = client.newCall(request).execute()
        if (!response.isSuccessful) {
            val code = response.code
            response.close()
            throw HttpException(code)
        }
        return response
    }

    override val id: Long by lazy { generateId(name, lang, versionId) }

    protected fun generateId(name: String, lang: String, versionId: Int): Long {
        val key = "${name.lowercase()}/$lang/$versionId"
        val bytes = MessageDigest.getInstance("MD5").digest(key.toByteArray())
        return (0..7).map { bytes[it].toLong() and 0xff shl 8 * (7 - it) }.reduce(Long::or) and Long.MAX_VALUE
    }

    // --- Popular Manga ---

    @Deprecated("Use the suspend API instead", ReplaceWith("getPopularManga"))
    override fun fetchPopularManga(page: Int): Observable<MangasPage> = Observable.fromCallable {
        executeSuccess(popularMangaRequest(page)).use { response ->
            popularMangaParse(response)
        }
    }

    @Suppress("DEPRECATION")
    override suspend fun getPopularManga(page: Int): MangasPage {
        return try {
            client.newCall(popularMangaRequest(page)).awaitSuccess().use { response ->
                popularMangaParse(response)
            }
        } catch (_: UnsupportedOperationException) {
            super.getPopularManga(page)
        }
    }

    protected open fun popularMangaRequest(page: Int): Request = throw UnsupportedOperationException()
    protected open fun popularMangaParse(response: Response): MangasPage = throw UnsupportedOperationException()

    // --- Search Manga ---

    @Deprecated("Use the suspend API instead", ReplaceWith("getSearchManga"))
    override fun fetchSearchManga(page: Int, query: String, filters: FilterList): Observable<MangasPage> = Observable.fromCallable {
        executeSuccess(searchMangaRequest(page, query, filters)).use { response ->
            searchMangaParse(response)
        }
    }

    @Suppress("DEPRECATION")
    override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage {
        return try {
            client.newCall(searchMangaRequest(page, query, filters)).awaitSuccess().use { response ->
                searchMangaParse(response)
            }
        } catch (_: UnsupportedOperationException) {
            super.getSearchManga(page, query, filters)
        }
    }

    protected open fun searchMangaRequest(page: Int, query: String, filters: FilterList): Request = throw UnsupportedOperationException()
    protected open fun searchMangaParse(response: Response): MangasPage = throw UnsupportedOperationException()

    // --- Latest Updates ---

    @Deprecated("Use the suspend API instead", ReplaceWith("getLatestUpdates"))
    override fun fetchLatestUpdates(page: Int): Observable<MangasPage> = Observable.fromCallable {
        executeSuccess(latestUpdatesRequest(page)).use { response ->
            latestUpdatesParse(response)
        }
    }

    @Suppress("DEPRECATION")
    override suspend fun getLatestUpdates(page: Int): MangasPage {
        return try {
            client.newCall(latestUpdatesRequest(page)).awaitSuccess().use { response ->
                latestUpdatesParse(response)
            }
        } catch (_: UnsupportedOperationException) {
            super.getLatestUpdates(page)
        }
    }

    protected open fun latestUpdatesRequest(page: Int): Request = throw UnsupportedOperationException()
    protected open fun latestUpdatesParse(response: Response): MangasPage = throw UnsupportedOperationException()

    // --- Manga Details & Chapters (1.6 combined getMangaUpdate) ---

    @Deprecated("Use the combined suspend API instead", ReplaceWith("getMangaUpdate"))
    override fun fetchMangaDetails(manga: SManga): Observable<SManga> = Observable.fromCallable {
        executeSuccess(mangaDetailsRequest(manga)).use { response ->
            mangaDetailsParse(response).apply { initialized = true }
        }
    }

    open fun mangaDetailsRequest(manga: SManga): Request {
        return Request.Builder().url(baseUrl + manga.url).headers(headers).build()
    }

    protected open fun mangaDetailsParse(response: Response): SManga = throw UnsupportedOperationException()

    @Deprecated("Use the combined suspend API instead", ReplaceWith("getMangaUpdate"))
    override fun fetchChapterList(manga: SManga): Observable<List<SChapter>> = Observable.fromCallable {
        executeSuccess(chapterListRequest(manga)).use { response ->
            chapterListParse(response)
        }
    }

    protected open fun chapterListRequest(manga: SManga): Request {
        return Request.Builder().url(baseUrl + manga.url).headers(headers).build()
    }

    protected open fun chapterListParse(response: Response): List<SChapter> = throw UnsupportedOperationException()

    @Suppress("DEPRECATION")
    override suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate = supervisorScope {
        val detailsDeferred = if (fetchDetails) {
            async {
                try {
                    client.newCall(mangaDetailsRequest(manga)).awaitSuccess().use { response ->
                        mangaDetailsParse(response).apply { initialized = true }
                    }
                } catch (_: UnsupportedOperationException) {
                    fetchMangaDetails(manga).awaitSingle()
                }
            }
        } else {
            null
        }
        val chaptersDeferred = if (fetchChapters) {
            async {
                try {
                    client.newCall(chapterListRequest(manga)).awaitSuccess().use { response ->
                        chapterListParse(response)
                    }
                } catch (_: UnsupportedOperationException) {
                    fetchChapterList(manga).awaitSingle()
                }
            }
        } else {
            null
        }
        SMangaUpdate(
            manga = detailsDeferred?.await() ?: manga,
            chapters = chaptersDeferred?.await() ?: chapters,
        )
    }

    // --- Page List ---

    @Deprecated("Use the suspend API instead", ReplaceWith("getPageList"))
    override fun fetchPageList(chapter: SChapter): Observable<List<Page>> = Observable.fromCallable {
        executeSuccess(pageListRequest(chapter)).use { response ->
            pageListParse(response)
        }
    }

    @Suppress("DEPRECATION")
    override suspend fun getPageList(chapter: SChapter): List<Page> {
        return try {
            client.newCall(pageListRequest(chapter)).awaitSuccess().use { response ->
                pageListParse(response)
            }
        } catch (_: UnsupportedOperationException) {
            fetchPageList(chapter).awaitSingle()
        }
    }

    protected open fun pageListRequest(chapter: SChapter): Request {
        return Request.Builder().url(baseUrl + chapter.url).headers(headers).build()
    }

    protected open fun pageListParse(response: Response): List<Page> = throw UnsupportedOperationException()

    // --- Image URL ---

    @Deprecated("Use the suspend API instead", ReplaceWith("getImageUrl"))
    open fun fetchImageUrl(page: Page): Observable<String> = Observable.fromCallable {
        executeSuccess(imageUrlRequest(page)).use { response ->
            imageUrlParse(response)
        }
    }

    protected open fun imageUrlRequest(page: Page): Request {
        return Request.Builder().url(page.url).headers(headers).build()
    }

    protected open fun imageUrlParse(response: Response): String = throw UnsupportedOperationException()

    @Suppress("DEPRECATION")
    open suspend fun getImageUrl(page: Page): String {
        return try {
            client.newCall(imageUrlRequest(page)).awaitSuccess().use { response ->
                imageUrlParse(response)
            }
        } catch (_: UnsupportedOperationException) {
            fetchImageUrl(page).awaitSingle()
        }
    }

    protected open fun imageRequest(page: Page): Request {
        return Request.Builder().url(page.imageUrl ?: page.url).headers(headers).build()
    }

    /**
     * Public host bridge executing [imageRequest] through this source's own
     * [client] (preserving custom OkHttp interceptors, image descramblers,
     * DoH, Cloudflare clearance, and HTTP/2 pooling).
     */
    open suspend fun getImage(page: Page): Response {
        return client.newCall(imageRequest(page)).awaitSuccess()
    }

    /** Public host bridge for building a source-authenticated image [Request]. */
    fun buildImageRequest(page: Page): Request = imageRequest(page)

    // --- URL helpers ---

    open fun getMangaUrl(manga: SManga): String = mangaDetailsRequest(manga).url.toString()
    open fun getChapterUrl(chapter: SChapter): String = pageListRequest(chapter).url.toString()

    fun SChapter.setUrlWithoutDomain(url: String) {
        this.url = getUrlWithoutDomain(url)
    }

    fun SManga.setUrlWithoutDomain(url: String) {
        this.url = getUrlWithoutDomain(url)
    }

    private fun getUrlWithoutDomain(orig: String): String {
        return try {
            val uri = URI(orig.replace(" ", "%20"))
            var out = uri.path ?: ""
            if (uri.query != null) out += "?" + uri.query
            if (uri.fragment != null) out += "#" + uri.fragment
            out
        } catch (_: URISyntaxException) {
            orig
        }
    }

    @Deprecated("All modifications should be done when constructing the chapter")
    open fun prepareNewChapter(chapter: SChapter, manga: SManga) {}

    companion object {
        const val DEFAULT_USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    }
}
