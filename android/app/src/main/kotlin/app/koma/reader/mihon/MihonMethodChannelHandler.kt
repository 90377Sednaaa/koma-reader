package app.koma.reader.mihon

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.webkit.WebSettings
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.interceptor.ClearanceUserAgents
import eu.kanade.tachiyomi.network.interceptor.CloudflareChallengeException
import eu.kanade.tachiyomi.network.interceptor.CloudflareSolver
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.supervisorScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import okhttp3.Request

class MihonMethodChannelHandler(
    private val context: Context,
    managerProvider: () -> MihonExtensionManager
) : MethodChannel.MethodCallHandler {
    constructor(
        context: Context,
        manager: MihonExtensionManager
    ) : this(context, { manager })

    // Lazily resolved on the first Dispatchers.IO call so MainActivity never
    // blocks the Android UI thread initializing OkHttp/Injekt/SharedPreferences.
    private val manager: MihonExtensionManager by lazy(managerProvider)
    private val tag = "MihonMethodChannel"
    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * A failing native call must never take the whole host down: [SupervisorJob]
     * keeps one failed child from cancelling its siblings, and the handler
     * records the exception instead of letting it escape the dispatcher.
     */
    private val nativeExceptionHandler = CoroutineExceptionHandler { _, e ->
        Log.e(tag, "Uncaught native extension failure", e)
        MihonBreadcrumb.mark(
            "UNCAUGHT ${e.javaClass.simpleName}: ${e.message ?: "no message"}"
        )
    }
    private val scope =
        CoroutineScope(SupervisorJob() + Dispatchers.IO + nativeExceptionHandler)

    private val memoCache: MutableMap<String, JsonObject>
        get() = manager.sharedMemoCache
    private val updateCoordinator: MangaUpdateCoordinator
        get() = manager.sharedUpdateCoordinator
    private val searchSemaphore = Semaphore(5)
    private val imageCache by lazy { NativeImageCache(context.cacheDir) }
    private val resolvedPageUrlCache = TimedUrlCache(
        maxSize = 512,
        ttlMs = TimedUrlCache.DEFAULT_TTL_MS,
    )

    /** Serialized `getFilters` payloads, keyed by source id. The serialized
     *  form is immutable JSON, so caching it cannot leak mutated filter state
     *  into a search (searches build their own FilterList). */
    private val filtersCache = java.util.Collections.synchronizedMap(
        object : LinkedHashMap<String, List<Map<String, Any?>>>(8, 0.75f, true) {
            override fun removeEldestEntry(
                eldest: MutableMap.MutableEntry<String, List<Map<String, Any?>>>?
            ): Boolean = size > 8
        }
    )

    /** Bounded, access-ordered LRU used for the per-identity caches so a long
     *  session cannot grow them without bound. */
    private fun <K, V> boundedLru(maxSize: Int) = java.util.Collections.synchronizedMap(
        object : LinkedHashMap<K, V>(maxSize, 0.75f, true) {
            override fun removeEldestEntry(
                eldest: MutableMap.MutableEntry<K, V>?
            ): Boolean = size > maxSize
        }
    )

    /** Uniform memo-cache key: `sourceId:kind:url` (kind `manga` or
     *  `chapter`). The Dart-side persistent mirror (MihonMemoStore) builds
     *  the identical string, so both layers agree on where a memo lives. The
     *  namespacing also stops two extensions whose chapter urls collide
     *  (`/chapter/1`) from contaminating each other's memo. */
    private fun memoKey(sourceId: Long, kind: String, url: String): String =
        "$sourceId:$kind:$url"

    private class SafeReply(
        private val rawResult: MethodChannel.Result,
        private val mainHandler: Handler,
        private val tag: String
    ) {
        private val replied = java.util.concurrent.atomic.AtomicBoolean(false)

        fun success(data: Any?) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post {
                    try {
                        rawResult.success(data)
                    } catch (e: Throwable) {
                        Log.e(tag, "Failed to submit success reply: ${e.message}")
                    }
                }
            }
        }

        fun error(code: String, message: String?, details: Any? = null) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post {
                    try {
                        rawResult.error(code, message, details)
                    } catch (e: Throwable) {
                        Log.e(tag, "Failed to submit error reply: ${e.message}")
                    }
                }
            }
        }

        fun notImplemented() {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post {
                    try {
                        rawResult.notImplemented()
                    } catch (e: Throwable) {
                        Log.e(tag, "Failed to submit notImplemented reply: ${e.message}")
                    }
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val safeReply = SafeReply(result, mainHandler, tag)
        val method = call.method
        val startedAt = android.os.SystemClock.elapsedRealtime()
        val trackBreadcrumb =
            method != "fetchImageToFile" && method != "cancelImageFetches"
        scope.launch {
            // Written off the Android Main thread so channel dispatch never
            // contends on MihonBreadcrumb.lock or starts its HandlerThread.
            // Skip high-frequency image proxy calls so reader page loads do
            // not churn flash storage on every page turn.
            if (trackBreadcrumb) {
                MihonBreadcrumb.mark("$method begin")
            }
            try {
                when (call.method) {
                    "listExtensions" -> {
                        val includeIcons = call.argument<Boolean>("includeIcons") ?: true
                        val list = manager.listExtensions(includeIcons = includeIcons)
                        safeReply.success(list)
                    }

                    "installExtension" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            safeReply.error("INVALID_ARG", "path is required")
                            return@launch
                        }
                        // Repository installs carry the expected package name and
                        // the repository's signing fingerprint; the manager hard-
                        // blocks on mismatch (D2). Local file-picker installs send
                        // neither - null skips that validation.
                        val expectedPkg = call.argument<String>("expectedPkg")
                        val expectedSignature = call.argument<String>("expectedSignature")
                        try {
                            manager.installExtensionOrThrow(path, expectedPkg, expectedSignature)
                            invalidateCachesIfStale()
                            safeReply.success(true)
                        } catch (e: MihonExtensionManager.InstallRejectionException) {
                            safeReply.error(e.code, e.message)
                        }
                    }

                    "extractExtensionIconToFile" -> {
                        val pkg = call.argument<String>("pkg")
                        val outPath = call.argument<String>("outPath")
                        if (pkg.isNullOrBlank() || outPath.isNullOrBlank()) {
                            safeReply.error("INVALID_ARG", "pkg and outPath are required")
                            return@launch
                        }
                        val ok = manager.extractExtensionIconToFile(pkg, outPath)
                        safeReply.success(ok)
                    }

                    "uninstallExtension" -> {
                        val pkg = call.argument<String>("pkg")
                        if (pkg == null) {
                            safeReply.error("INVALID_ARG", "pkg is required")
                            return@launch
                        }
                        val success = manager.uninstallExtension(pkg)
                        safeReply.success(success)
                    }

                    "getPopular" -> {
                        invalidateCachesIfStale()
                        val sourceId = getSourceId(call)
                        val page = call.argument<Int>("page") ?: 1
                        val source = manager.getSource(sourceId) as? CatalogueSource
                        if (source == null) {
                            safeReply.success(
                                emptyPage("Source $sourceId is not installed or is not a catalogue source")
                            )
                            return@launch
                        }
                        val mangasPage = try {
                            withTimeoutOrNull(15_000L) {
                                source.getPopularManga(page)
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getPopular on source $sourceId failed: ${e.message}")
                            // Never swallow: an empty shelf must be explainable,
                            // otherwise the reader is told "no titles found".
                            safeReply.success(failedPage(e))
                            return@launch
                        }
                        if (mangasPage == null) {
                            safeReply.success(emptyPage("timed out after 15s"))
                        } else {
                            safeReply.success(pagePayload(mangasPage, sourceId))
                        }
                    }

                    "getLatest" -> {
                        invalidateCachesIfStale()
                        val sourceId = getSourceId(call)
                        val page = call.argument<Int>("page") ?: 1
                        val source = manager.getSource(sourceId) as? CatalogueSource
                        if (source == null) {
                            safeReply.success(
                                emptyPage("Source $sourceId is not installed or is not a catalogue source")
                            )
                            return@launch
                        }
                        if (!source.supportsLatest) {
                            safeReply.success(
                                mapOf<String, Any?>(
                                    "entries" to emptyList<Any>(),
                                    "hasMore" to false,
                                    "supportsLatest" to false,
                                ),
                            )
                            return@launch
                        }
                        val mangasPage = try {
                            withTimeoutOrNull(15_000L) {
                                source.getLatestUpdates(page)
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getLatest on source $sourceId failed: ${e.message}")
                            safeReply.success(failedPage(e))
                            return@launch
                        }
                        if (mangasPage == null) {
                            safeReply.success(emptyPage("timed out after 15s"))
                        } else {
                            safeReply.success(
                                pagePayload(mangasPage, sourceId) + ("supportsLatest" to true),
                            )
                        }
                    }

                    "search" -> {
                        invalidateCachesIfStale()
                        val sourceId = getSourceId(call)
                        val page = call.argument<Int>("page") ?: 1
                        val query = call.argument<String>("query") ?: ""
                        @Suppress("UNCHECKED_CAST")
                        val filtersRaw = call.argument<List<Map<String, Any?>>>("filters") ?: emptyList()

                        val source = manager.getSource(sourceId) as? CatalogueSource
                        if (source == null) {
                            safeReply.success(
                                emptyPage("Source $sourceId is not installed or is not a catalogue source")
                            )
                            return@launch
                        }
                        val mangasPage = try {
                            withTimeoutOrNull(15_000L) {
                                searchSemaphore.withPermit {
                                    val filterList = try { source.getFilterList() } catch (_: Throwable) { FilterList() }
                                    if (filtersRaw.isNotEmpty()) {
                                        try {
                                            manager.applyFilters(filterList, filtersRaw)
                                        } catch (e: Throwable) {
                                            Log.w(tag, "applyFilters on source $sourceId failed: ${e.message}")
                                        }
                                    }
                                    source.getSearchManga(page, query, filterList)
                                }
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "search on source $sourceId failed: ${e.message}")
                            safeReply.success(failedPage(e))
                            return@launch
                        }
                        if (mangasPage == null) {
                            safeReply.success(emptyPage("timed out after 15s"))
                        } else {
                            safeReply.success(pagePayload(mangasPage, sourceId))
                        }
                    }

                    "getDetails" -> {
                        val sourceId = getSourceId(call)
                        val mangaUrl = call.argument<String>("url") ?: ""
                        val memoStr = call.argument<String>("memo")
                        val title = call.argument<String>("title")
                        val source = manager.getSource(sourceId)
                        if (source == null) {
                            safeReply.error("SOURCE_NOT_FOUND", "Source $sourceId not found")
                            return@launch
                        }
                        val update = try {
                            withTimeoutOrNull(20_000L) {
                                fetchOrGetMangaUpdate(
                                    source = source,
                                    sourceId = sourceId,
                                    mangaUrl = mangaUrl,
                                    memoStr = memoStr,
                                    title = title,
                                    fetchDetails = true,
                                    fetchChapters = false,
                                )
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getDetails on source $sourceId failed: ${e.message}")
                            safeReply.error("SOURCE_ERROR", describeError(e))
                            return@launch
                        }
                        if (update == null) {
                            safeReply.error("TIMEOUT", "details timed out after 20s")
                            return@launch
                        }
                        if (update.detailsError != null) {
                            // A details-only fetch no longer proves the source is
                            // healthy, so probe the chapter list once: a clean,
                            // non-empty reply means only the optional metadata
                            // parse broke, and the partial manga beats failing
                            // background detail enrichment outright.
                            val sourceHealthy = try {
                                withTimeoutOrNull(8_000L) {
                                    val probe = fetchOrGetMangaUpdate(
                                        source = source,
                                        sourceId = sourceId,
                                        mangaUrl = mangaUrl,
                                        memoStr = memoStr,
                                        title = title,
                                        fetchDetails = false,
                                        fetchChapters = true,
                                    )
                                    probe.chaptersError == null && probe.chapters.isNotEmpty()
                                } ?: false
                            } catch (e: Throwable) {
                                false
                            }
                            if (sourceHealthy) {
                                Log.w(
                                    tag,
                                    "getDetails on source $sourceId degraded to partial entry: ${update.detailsError.message}",
                                )
                                safeReply.success(serializeManga(update.manga, sourceId))
                                return@launch
                            }
                            Log.w(
                                tag,
                                "getDetails on source $sourceId failed: ${update.detailsError.message}",
                            )
                            safeReply.error("SOURCE_ERROR", describeError(update.detailsError))
                            return@launch
                        }
                        safeReply.success(serializeManga(update.manga, sourceId))
                    }

                    "getChapters" -> {
                        val sourceId = getSourceId(call)
                        val mangaUrl = call.argument<String>("url") ?: ""
                        val memoStr = call.argument<String>("memo")
                        val title = call.argument<String>("title")
                        val source = manager.getSource(sourceId)
                        if (source == null) {
                            safeReply.error("SOURCE_NOT_FOUND", "Source $sourceId not found")
                            return@launch
                        }
                        val update = try {
                            withTimeoutOrNull(20_000L) {
                                var outcome = fetchOrGetMangaUpdate(
                                    source = source,
                                    sourceId = sourceId,
                                    mangaUrl = mangaUrl,
                                    memoStr = memoStr,
                                    title = title,
                                    fetchDetails = false,
                                    fetchChapters = true,
                                )
                                // A few extensions only discover their chapter
                                // list while parsing the details page. An empty,
                                // clean result is the signal to pay for details
                                // once rather than report "no chapters" forever.
                                if (outcome.chaptersError == null &&
                                    outcome.chapters.isEmpty()
                                ) {
                                    val withDetails = fetchOrGetMangaUpdate(
                                        source = source,
                                        sourceId = sourceId,
                                        mangaUrl = mangaUrl,
                                        memoStr = memoStr,
                                        title = title,
                                        fetchDetails = true,
                                        fetchChapters = true,
                                    )
                                    if (withDetails.chapters.isNotEmpty() ||
                                        withDetails.chaptersError != null
                                    ) {
                                        outcome = withDetails
                                    }
                                }
                                outcome
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getChapters on source $sourceId failed: ${e.message}")
                            // A list-shaped method must reply a typed error,
                            // never a page-shaped map: Dart casts the reply
                            // to List<dynamic>, so a map would throw a
                            // TypeError and the real reason ("timed out",
                            // "blocked by Cloudflare") would be lost.
                            safeReply.error("SOURCE_ERROR", describeError(e))
                            return@launch
                        }
                        if (update == null) {
                            safeReply.error("TIMEOUT", "chapters timed out after 20s")
                            return@launch
                        }
                        if (update.chaptersError != null) {
                            Log.w(
                                tag,
                                "getChapters on source $sourceId failed: ${update.chaptersError.message}",
                            )
                            safeReply.error("SOURCE_ERROR", describeError(update.chaptersError))
                            return@launch
                        }
                        val list = update.chapters.map { serializeChapter(it, sourceId) }
                        safeReply.success(list)
                    }

                    "getPages" -> {
                        val sourceId = getSourceId(call)
                        val chapterUrl = call.argument<String>("url") ?: ""
                        val source = manager.getSource(sourceId)
                        if (source == null) {
                            safeReply.error("SOURCE_NOT_FOUND", "Source $sourceId not found")
                            return@launch
                        }
                        val schapter = SChapter.create().apply {
                            url = chapterUrl
                            val memoStr = call.argument<String>("memo")
                            if (!memoStr.isNullOrEmpty()) {
                                try {
                                    memo = Json.parseToJsonElement(memoStr).jsonObject
                                } catch (_: Exception) {}
                            } else {
                                memoCache[memoKey(sourceId, "chapter", chapterUrl)]?.let { memo = it }
                            }
                        }
                        val pages = try {
                            withTimeoutOrNull(20_000L) { source.getPageList(schapter) }
                        } catch (e: Throwable) {
                            Log.w(tag, "getPages on source $sourceId failed: ${e.message}")
                            // List-shaped method: typed error, never a
                            // page-shaped map (see getChapters).
                            safeReply.error("SOURCE_ERROR", describeError(e))
                            return@launch
                        }
                        if (pages == null) {
                            safeReply.error("TIMEOUT", "pages timed out after 20s")
                            return@launch
                        }
                        // A page without an imageUrl must not leak the
                        // chapter's HTML page url into the reader as a broken
                        // image: extensions built on plain HttpSource defer
                        // the real url to getImageUrl. Resolve the deferred
                        // urls here, inside their own bounded window, so one
                        // slow page can never wedge the reply - whatever is
                        // unresolved by the deadline falls back to the page
                        // url in serializePage. runCatching keeps one broken
                        // page from failing the whole chapter, and the
                        // isActive gate stops the loop after the deadline:
                        // getImageUrl's default body is a blocking call that
                        // cannot observe cancellation, so only the one
                        // in-flight request may outlive the window.
                        val lazyPages = call.argument<Boolean>("lazy") ?: false
                        val httpSource = source as? HttpSource
                        if (httpSource != null) {
                            if (lazyPages) {
                                for (page in pages) {
                                    if (page.imageUrl == null && page.url.isNotBlank()) {
                                        resolvedPageUrlCache["$sourceId:${page.url}"]?.let { cachedUrl ->
                                            page.imageUrl = cachedUrl
                                        }
                                    }
                                }
                            } else {
                                val deferredPages = pages.filter { it.imageUrl == null }
                                if (deferredPages.isNotEmpty()) {
                                    val pageSem = Semaphore(3)
                                    withTimeoutOrNull(20_000L) {
                                        coroutineScope {
                                            deferredPages.map { page ->
                                                async {
                                                    pageSem.withPermit {
                                                        if (!isActive) return@withPermit
                                                        val resolved = try {
                                                            httpSource.getImageUrl(page)
                                                        } catch (ce: CancellationException) {
                                                            throw ce
                                                        } catch (_: Throwable) {
                                                            null
                                                        }
                                                        if (!resolved.isNullOrBlank()) {
                                                            page.imageUrl = resolved
                                                            if (page.url.isNotBlank()) {
                                                                resolvedPageUrlCache["$sourceId:${page.url}"] = resolved
                                                            }
                                                        }
                                                    }
                                                }
                                            }.awaitAll()
                                        }
                                    }
                                }
                            }
                        }
                        val list = pages.map { serializePage(it, preserveNullImageUrl = lazyPages) }
                        safeReply.success(list)
                    }

                    "resolvePageUrl" -> {
                        val sourceId = getSourceId(call)
                        val pageIndex = call.argument<Int>("index") ?: 0
                        val pageUrl = call.argument<String>("url") ?: ""
                        val existingImageUrl = call.argument<String>("imageUrl")
                        val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
                        if (!forceRefresh && !existingImageUrl.isNullOrBlank()) {
                            safeReply.success(existingImageUrl)
                            return@launch
                        }
                        if (sourceId <= 0L || pageUrl.isBlank()) {
                            safeReply.error("INVALID_ARGS", "sourceId and url are required")
                            return@launch
                        }
                        val cacheKey = "$sourceId:$pageUrl"
                        if (forceRefresh) {
                            resolvedPageUrlCache.evict(cacheKey)
                        } else {
                            resolvedPageUrlCache[cacheKey]?.let { cached ->
                                safeReply.success(cached)
                                return@launch
                            }
                        }
                        val httpSource = manager.getSource(sourceId) as? HttpSource
                        if (httpSource == null) {
                            safeReply.error("NO_SOURCE", "Source $sourceId not loaded")
                            return@launch
                        }
                        val resolved = try {
                            withTimeoutOrNull(15_000L) {
                                httpSource.getImageUrl(Page(pageIndex, pageUrl, null))
                            }
                        } catch (e: Throwable) {
                            safeReply.error("SOURCE_ERROR", describeError(e))
                            return@launch
                        }
                        if (resolved == null) {
                            safeReply.error("TIMEOUT", "page url resolution timed out")
                            return@launch
                        }
                        if (resolved.isBlank()) {
                            safeReply.error("EMPTY_IMAGE_URL", "extension returned an empty image URL")
                            return@launch
                        }
                        resolvedPageUrlCache[cacheKey] = resolved
                        safeReply.success(resolved)
                    }

                    "evictPageUrl" -> {
                        val sourceId = getSourceId(call)
                        val pageUrl = call.argument<String>("url") ?: ""
                        if (sourceId > 0L && pageUrl.isNotBlank()) {
                            resolvedPageUrlCache.evict("$sourceId:$pageUrl")
                        }
                        safeReply.success(true)
                    }

                    "resolvePageUrls" -> {
                        val sourceId = getSourceId(call)
                        val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
                        @Suppress("UNCHECKED_CAST")
                        val rawPages = call.argument<List<Map<String, Any?>>>("pages")
                        if (sourceId <= 0L) {
                            safeReply.error("INVALID_ARGS", "sourceId is required")
                            return@launch
                        }
                        if (rawPages.isNullOrEmpty()) {
                            safeReply.success(emptyMap<Int, String>())
                            return@launch
                        }
                        val httpSource = manager.getSource(sourceId) as? HttpSource
                        if (httpSource == null) {
                            safeReply.error("NO_SOURCE", "Source $sourceId not loaded")
                            return@launch
                        }
                        val results = java.util.concurrent.ConcurrentHashMap<Int, String>()
                        val pending = ArrayList<Pair<Int, String>>(rawPages.size)
                        for (raw in rawPages) {
                            val pageIndex = (raw["index"] as? Number)?.toInt() ?: continue
                            val existing = (raw["imageUrl"] as? String)?.trim()
                            if (!forceRefresh && !existing.isNullOrEmpty()) {
                                results[pageIndex] = existing
                                continue
                            }
                            val pageUrl = (raw["url"] as? String)?.trim().orEmpty()
                            if (pageUrl.isEmpty()) continue
                            val cacheKey = "$sourceId:$pageUrl"
                            if (forceRefresh) {
                                resolvedPageUrlCache.evict(cacheKey)
                            } else {
                                val cached = resolvedPageUrlCache[cacheKey]
                                if (!cached.isNullOrBlank()) {
                                    results[pageIndex] = cached
                                    continue
                                }
                            }
                            pending.add(pageIndex to pageUrl)
                        }
                        if (pending.isNotEmpty()) {
                            val pageSem = Semaphore(3)
                            withTimeoutOrNull(20_000L) {
                                coroutineScope {
                                    pending.map { (pageIndex, pageUrl) ->
                                        async {
                                            pageSem.withPermit {
                                                if (!isActive) return@withPermit
                                                val resolved = try {
                                                    httpSource.getImageUrl(
                                                        Page(pageIndex, pageUrl, null)
                                                    )
                                                } catch (ce: CancellationException) {
                                                    throw ce
                                                } catch (_: Throwable) {
                                                    null
                                                }?.trim()
                                                if (!resolved.isNullOrEmpty()) {
                                                    resolvedPageUrlCache["$sourceId:$pageUrl"] =
                                                        resolved
                                                    results[pageIndex] = resolved
                                                }
                                            }
                                        }
                                    }.awaitAll()
                                }
                            }
                        }
                        safeReply.success(HashMap(results))
                    }

                    "fetchImageToFile" -> {
                        val sourceId = getSourceId(call)
                        val url = call.argument<String>("url")
                        val pageUrl = call.argument<String>("pageUrl") ?: ""
                        val pageIndex = call.argument<Int>("pageIndex") ?: 0
                        val pool = call.argument<String>("pool") ?: "reader"
                        val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
                        val fetchTag = call.argument<String>("tag")
                        if (url.isNullOrBlank()) {
                            safeReply.error("INVALID_ARGS", "url is required")
                            return@launch
                        }
                        val trimmedUrl = url.trim()
                        // Fast-path disk hit for already-absolute URLs: skip
                        // source lookup, extension header/imageRequest building,
                        // and cache-epoch checks whenever the file is already
                        // warm in NativeImageCache.
                        if (!forceRefresh &&
                            (trimmedUrl.startsWith("http://") ||
                                trimmedUrl.startsWith("https://"))
                        ) {
                            imageCache.peekCachedFile(sourceId, pool, trimmedUrl)
                                ?.let { cached ->
                                    safeReply.success(cached.absolutePath)
                                    return@launch
                                }
                        }
                        invalidateCachesIfStale()
                        NetworkHelper.INSTANCE.attachContext(context)
                        val httpSource = sourceId.takeIf { it > 0L }?.let { manager.getSource(it) as? HttpSource }
                        val client = httpSource?.client ?: NetworkHelper.INSTANCE.client
                        val resolvedUrl = when {
                            trimmedUrl.startsWith("//") -> "https:$trimmedUrl"
                            trimmedUrl.startsWith("/") && httpSource != null && httpSource.baseUrl.isNotBlank() ->
                                "${httpSource.baseUrl.trimEnd('/')}$trimmedUrl"
                            else -> trimmedUrl
                        }
                        val baseRequest = try {
                            if (pool == "cover") {
                                if (httpSource != null) {
                                    Request.Builder().url(resolvedUrl).headers(httpSource.headers).build()
                                } else {
                                    Request.Builder().url(resolvedUrl).build()
                                }
                            } else {
                                httpSource?.buildImageRequest(Page(pageIndex, pageUrl, resolvedUrl))
                                    ?: Request.Builder().url(resolvedUrl).build()
                            }
                        } catch (e: Throwable) {
                            safeReply.error("INVALID_URL", describeError(e))
                            return@launch
                        }
                        // Ensure image requests carry an `Accept: image/*` header so
                        // extensionless CDN URLs hit the 35ms image rate limit rather
                        // than the 150ms scrape limit.
                        val request = if (baseRequest.header("Accept") == null) {
                            baseRequest.newBuilder()
                                .header("Accept", "image/avif,image/webp,image/apng,image/*,*/*;q=0.8")
                                .build()
                        } else {
                            baseRequest
                        }
                        val file = try {
                            withTimeoutOrNull(30_000L) {
                                imageCache.fetchToFile(
                                    sourceId = sourceId,
                                    url = resolvedUrl,
                                    pool = pool,
                                    client = client,
                                    request = request,
                                    forceRefresh = forceRefresh,
                                    tag = fetchTag,
                                )
                            }
                        } catch (e: Throwable) {
                            safeReply.error("SOURCE_ERROR", describeError(e))
                            return@launch
                        }
                        if (file == null) {
                            safeReply.error("TIMEOUT", "image fetch timed out after 30s")
                            return@launch
                        }
                        safeReply.success(file.absolutePath)
                    }

                    "cancelImageFetches" -> {
                        val fetchTag = call.argument<String>("tag")
                        val keepUrls = call.argument<List<*>>("keepUrls")
                            ?.mapNotNull { it?.toString()?.takeIf { s -> s.isNotBlank() } }
                            ?.toSet()
                        if (fetchTag != null && keepUrls != null) {
                            imageCache.cancelFetchesExcept(fetchTag, keepUrls)
                        } else {
                            imageCache.cancelFetches(fetchTag)
                        }
                        safeReply.success(true)
                    }

                    "getFilters" -> {
                        val sourceId = getSourceId(call)
                        val forceRefresh = call.argument<Boolean>("forceRefresh") == true
                        val cacheKey = sourceId.toString()
                        val epochAtStart = manager.cacheEpoch
                        invalidateCachesIfStale()
                        if (!forceRefresh) {
                            filtersCache[cacheKey]?.let { cached ->
                                if (cached.isNotEmpty()) {
                                    safeReply.success(
                                        mapOf<String, Any?>("filters" to cached, "error" to null)
                                    )
                                    return@launch
                                }
                            }
                        }
                        val source = manager.getSource(sourceId) as? CatalogueSource
                        if (source == null) {
                            safeReply.success(
                                mapOf(
                                    "filters" to emptyList<Any>(),
                                    "error" to "Source $sourceId is not installed or is not a catalogue source",
                                )
                            )
                            return@launch
                        }
                        val payload = try {
                            withTimeoutOrNull(20_000L) {
                                val serialized = manager.serializeFilters(source.getFilterList())
                                // Never cache an empty filter list or a lazy-loaded placeholder
                                // filter tree (e.g. Madara/MangaThemesia "Press 'Reset' to
                                // attempt to show the genres" or an empty Genres group), since
                                // extensions populate genres asynchronously after the first call.
                                if (manager.cacheEpoch == epochAtStart &&
                                    shouldCacheSerializedFilters(serialized)) {
                                    filtersCache[cacheKey] = serialized
                                }
                                mapOf<String, Any?>(
                                    "filters" to serialized,
                                    "error" to null,
                                )
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getFilters on source $sourceId failed: ${e.message}")
                            mapOf(
                                "filters" to emptyList<Any>(),
                                "error" to describeError(e),
                            )
                        }
                        val finalPayload = payload ?: mapOf(
                            "filters" to emptyList<Any>(),
                            "error" to "timed out after 20s",
                        )
                        safeReply.success(finalPayload)
                    }

                    "getImageHeaders" -> {
                        val sourceId = getSourceId(call)
                        val headersMap = mutableMapOf<String, String>()
                        // Task 3 Step 1 named this method, but the guard was
                        // missing: a cold getSource() miss loads and validates
                        // a whole APK, which could hang the reply forever.
                        // Bound it like every other source call; on timeout
                        // the reply is an empty map (headers are best-effort,
                        // the Dart side retries on the next read).
                        var sourceBaseUrl: String? = null
                        val headers = withTimeoutOrNull(20_000L) {
                            (manager.getSource(sourceId) as? HttpSource)?.let { source ->
                                sourceBaseUrl = source.baseUrl
                                source.headers
                            }
                        }
                        if (headers != null) {
                            for (i in 0 until headers.size) {
                                headersMap[headers.name(i)] = headers.value(i)
                            }
                        }

                        // Page images are fetched in Dart (CachedNetworkImage),
                        // NOT through the OkHttp client the Cloudflare
                        // interceptor guards. Carry a solved clearance into
                        // those requests. cf_clearance is bound to UA + IP, so
                        // the Dart image load must send the SAME UA the cookie
                        // was minted with - the headless solver's spoofed UA,
                        // or the visible WebView's real UA. Falling back to
                        // the extension's own UA (never a hardcoded one) is
                        // the only safe default when no solve was recorded.
                        val forUrl = call.argument<String>("url")
                            ?.takeIf { it.isNotBlank() }
                            ?: sourceBaseUrl
                        if (!forUrl.isNullOrBlank()) {
                            val cookie = try {
                                NetworkHelper.INSTANCE.cookieManager.getCookie(forUrl).orEmpty()
                            } catch (_: Throwable) {
                                ""
                            }
                            if (cookie.isNotBlank()) {
                                val existingCookieKey =
                                    headersMap.keys.firstOrNull { it.equals("Cookie", ignoreCase = true) }
                                val existingCookie =
                                    existingCookieKey?.let { headersMap.remove(it) }.orEmpty()
                                headersMap["Cookie"] = mergeCookieHeaders(existingCookie, cookie)
                            }
                            if (cookie.contains("cf_clearance=", ignoreCase = true)) {
                                val clearance =
                                    ClearanceUserAgents.clearanceFromCookieHeader(cookie)
                                val solvedUa = ClearanceUserAgents.get(forUrl, clearance)
                                val existingUaKey =
                                    headersMap.keys.firstOrNull { it.equals("User-Agent", ignoreCase = true) }
                                val existingUa = existingUaKey?.let { headersMap[it] }
                                if (!solvedUa.isNullOrBlank()) {
                                    if (existingUaKey != null) headersMap.remove(existingUaKey)
                                    headersMap["User-Agent"] = solvedUa
                                } else if (existingUa.isNullOrBlank()) {
                                    if (existingUaKey != null) headersMap.remove(existingUaKey)
                                    headersMap["User-Agent"] =
                                        NetworkHelper.INSTANCE.defaultUserAgent
                                }
                            }
                        }
                        safeReply.success(headersMap)
                    }

                    "clearCache" -> {
                        val includeCookies = call.argument<Boolean>("clearCookies") ?: true
                        if (includeCookies) {
                            try {
                                withTimeoutOrNull(10_000L) {
                                    NetworkHelper.INSTANCE.cookieManager.removeAllCookies(null)
                                    NetworkHelper.INSTANCE.cookieManager.flush()
                                }
                            } catch (_: Throwable) {
                                Log.w(tag, "clearCache cookie wipe failed")
                            }
                            ClearanceUserAgents.clear()
                        }
                        // Evict OkHttp's response cache and every handler-side
                        // memoized payload. Callers that want to keep logins
                        // and Cloudflare clearances pass `clearCookies: false`.
                        NetworkHelper.INSTANCE.clearHttpCache()
                        imageCache.clearAll()
                        resolvedPageUrlCache.clear()
                        memoCache.clear()
                        updateCoordinator.clearCache()
                        filtersCache.clear()
                        safeReply.success(true)
                    }

                    "flushCookies" -> {
                        try {
                            withTimeoutOrNull(10_000L) {
                                NetworkHelper.INSTANCE.cookieManager.flush()
                            }
                        } catch (_: Throwable) {
                            Log.w(tag, "flushCookies failed")
                        }
                        safeReply.success(true)
                    }

                    "clearCookies" -> {
                        val urls = call.argument<List<*>>("urls")
                            ?.mapNotNull { it?.toString()?.takeIf { s -> s.isNotBlank() } }
                            .orEmpty()
                        try {
                            withTimeoutOrNull(10_000L) {
                                val cm = NetworkHelper.INSTANCE.cookieManager
                                if (urls.isEmpty()) {
                                    cm.removeAllCookies(null)
                                    cm.flush()
                                    ClearanceUserAgents.clear()
                                    mainHandler.post {
                                        try {
                                            android.webkit.WebStorage.getInstance().deleteAllData()
                                        } catch (_: Throwable) {}
                                    }
                                } else {
                                    for (u in urls) {
                                        val host = ClearanceUserAgents.hostOf(u)
                                        val existing = cm.getCookie(u).orEmpty()
                                        for (part in existing.split(';')) {
                                            val name = part.substringBefore('=').trim()
                                            if (name.isNotEmpty()) {
                                                cm.setCookie(
                                                    u,
                                                    "$name=; Max-Age=0; Path=/"
                                                )
                                                if (host.isNotEmpty()) {
                                                    cm.setCookie(
                                                        u,
                                                        "$name=; Max-Age=0; Path=/; Domain=.$host"
                                                    )
                                                }
                                            }
                                        }
                                        ClearanceUserAgents.remove(u)
                                        CloudflareSolver.clearFailure(u)
                                    }
                                }
                                cm.flush()
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "clearCookies failed: ${e.message}")
                        }
                        safeReply.success(true)
                    }

                    "getHttpCacheSize" -> {
                        NetworkHelper.INSTANCE.attachContext(context)
                        safeReply.success(NetworkHelper.INSTANCE.httpCacheSizeBytes())
                    }

                    "getNativeImageCacheBytes" -> {
                        val pool = call.argument<String>("pool") ?: "reader"
                        safeReply.success(imageCache.poolCacheBytes(pool))
                    }

                    "clearNativeImagePool" -> {
                        val pool = call.argument<String>("pool") ?: "reader"
                        imageCache.clearPool(pool)
                        safeReply.success(true)
                    }

                    "getDohProvider" -> {
                        NetworkHelper.INSTANCE.attachContext(context)
                        safeReply.success(NetworkHelper.INSTANCE.getDohProvider())
                    }

                    "setDohProvider" -> {
                        NetworkHelper.INSTANCE.attachContext(context)
                        val provider = call.argument<String>("provider")
                        val applied = NetworkHelper.INSTANCE.setDohProvider(provider)
                        safeReply.success(applied)
                    }

                    "getSourcePreferences" -> {
                        val sourceId = getSourceId(call)
                        if (sourceId <= 0L) {
                            safeReply.success(emptyList<Map<String, Any?>>())
                            return@launch
                        }
                        val source = manager.getSource(sourceId)
                        if (source == null) {
                            safeReply.error("NO_SOURCE", "Source $sourceId is not loaded")
                            return@launch
                        }
                        try {
                            val prefs = withTimeoutOrNull(10_000L) {
                                withContext(Dispatchers.Main) {
                                    MihonSourcePreferences.getPreferencesOrThrow(context, source, sourceId)
                                }
                            }
                            if (prefs == null) {
                                safeReply.error("TIMEOUT", "Loading extension settings timed out")
                            } else {
                                safeReply.success(prefs)
                            }
                        } catch (e: Throwable) {
                            Log.w(tag, "getSourcePreferences($sourceId) failed: ${e.message}")
                            safeReply.error("PREFS_ERROR", describeError(e))
                        }
                    }

                    "setSourcePreference" -> {
                        val sourceId = getSourceId(call)
                        val key = call.argument<String>("key")
                        val value = call.argument<Any>("value")
                        if (sourceId <= 0L || key.isNullOrBlank()) {
                            safeReply.success(false)
                            return@launch
                        }
                        val source = manager.getSource(sourceId)
                        val saved = withTimeoutOrNull(10_000L) {
                            withContext(Dispatchers.Main) {
                                MihonSourcePreferences.setPreference(
                                    context,
                                    source,
                                    sourceId,
                                    key,
                                    value,
                                )
                            }
                        } ?: false
                        if (saved) {
                            filtersCache.remove(sourceId.toString())
                            resolvedPageUrlCache.evictByPrefix("$sourceId:")
                            updateCoordinator.clearCache()
                            manager.invalidateSourceInstance(sourceId)
                        }
                        safeReply.success(saved)
                    }

                    "clickSourcePreference" -> {
                        val sourceId = getSourceId(call)
                        val key = call.argument<String>("key")
                        if (sourceId <= 0L || key.isNullOrBlank()) {
                            safeReply.success(false)
                            return@launch
                        }
                        val source = manager.getSource(sourceId)
                        val clicked = withTimeoutOrNull(10_000L) {
                            withContext(Dispatchers.Main) {
                                MihonSourcePreferences.clickPreference(
                                    context,
                                    source,
                                    sourceId,
                                    key,
                                )
                            }
                        } ?: false
                        if (clicked) {
                            filtersCache.remove(sourceId.toString())
                            resolvedPageUrlCache.evictByPrefix("$sourceId:")
                            updateCoordinator.clearCache()
                        }
                        safeReply.success(clicked)
                    }

                    // Dart-side HTTP callers using Dio rather than the native
                    // OkHttp client can invoke this to run the same hidden
                    // WebView solver, then read the cookie header back below
                    // and retry their request with it.
                    "solveCloudflare" -> {
                        val url = call.argument<String>("url")
                        val ua = call.argument<String>("userAgent")
                        val method = call.argument<String>("method")
                        val headers = call.argument<Map<*, *>>("headers")
                            ?.entries
                            ?.mapNotNull { (key, value) ->
                                val name = key?.toString()?.trim().orEmpty()
                                val headerValue = value?.toString().orEmpty()
                                if (name.isEmpty() || headerValue.isEmpty()) {
                                    null
                                } else {
                                    name to headerValue
                                }
                            }
                            ?.toMap()
                            ?: emptyMap()
                        if (url.isNullOrBlank()) {
                            safeReply.success(
                                mapOf(
                                    "solved" to false,
                                    "reason" to "missing url",
                                    "interactive" to false,
                                ),
                            )
                        } else {
                            // cf_clearance is bound to UA + IP, so the solver
                            // must spoof the SAME UA the extension's OkHttp
                            // requests send (HttpSource headers). Defaulting to
                            // NetworkHelper's Android UA minted a clearance the
                            // very next desktop-UA request could not use.
                            val effectiveUa = ua?.takeIf { it.isNotBlank() }
                                ?: sourceUserAgent(getSourceId(call))
                                ?: NetworkHelper.INSTANCE.defaultUserAgent
                            val result = withTimeoutOrNull(25_000L) {
                                CloudflareSolver.solve(
                                    url = url,
                                    userAgent = effectiveUa,
                                    headers = headers,
                                    method = method?.takeIf { it.isNotBlank() } ?: "GET",
                                    // Scrapers are not inside the 15s browse
                                    // guard, so give a real challenge more time
                                    // than the interceptor path.
                                    timeoutMs = 15_000L,
                                    // The user asked for this explicitly, so a
                                    // failure recorded seconds ago by a browse
                                    // call must not answer it.
                                    force = true,
                                )
                            }
                            safeReply.success(
                                result?.let {
                                    mapOf(
                                        "solved" to it.solved,
                                        "reason" to it.reason,
                                        "interactive" to it.interactive,
                                    )
                                } ?: mapOf(
                                    "solved" to false,
                                    "reason" to "solve timed out",
                                    "interactive" to false,
                                ),
                            )
                        }
                    }

                    // The visible WebView (SeriesWebViewScreen) shares the
                    // system CookieManager with this process. After the reader
                    // completes an interactive challenge, record the WebView's
                    // own UA - the cookie is bound to it, and the Flutter
                    // WebView cannot rewrite its Sec-CH-UA metadata the way the
                    // headless solver can. `previousClearance` makes this a
                    // no-op when the user merely viewed the page without
                    // minting a new cookie.
                    "finalizeWebViewSolve" -> {
                        val url = call.argument<String>("url")
                        val previous = call.argument<String>("previousClearance")
                        val reportedUa = call.argument<String>("userAgent")
                        val reply = if (url.isNullOrBlank()) {
                            mapOf("solved" to false, "userAgent" to null)
                        } else {
                            withTimeoutOrNull(10_000L) {
                                val current = CloudflareSolver.clearanceValue(url)
                                if (current != null && current != previous) {
                                    val ua = reportedUa?.takeIf { it.isNotBlank() }
                                        ?: try {
                                            WebSettings.getDefaultUserAgent(context)
                                        } catch (_: Throwable) {
                                            NetworkHelper.INSTANCE.defaultUserAgent
                                        }
                                    ClearanceUserAgents.put(url, current, ua)
                                    // A manual solve that actually minted a
                                    // clearance must release the memo, or the
                                    // next browse is refused for up to 30s
                                    // with the old headless failure.
                                    CloudflareSolver.forgetFailures(url)
                                    try {
                                        NetworkHelper.INSTANCE.cookieManager.flush()
                                    } catch (_: Throwable) {
                                        // The jar already holds the cookie.
                                    }
                                    mapOf("solved" to true, "userAgent" to ua)
                                } else {
                                    mapOf("solved" to false, "userAgent" to null)
                                }
                            } ?: mapOf("solved" to false, "userAgent" to null)
                        }
                        safeReply.success(reply)
                    }

                    "getCookieHeader" -> {
                        val url = call.argument<String>("url")
                        val header = if (url.isNullOrBlank()) {
                            ""
                        } else {
                            try {
                                NetworkHelper.INSTANCE.cookieManager.getCookie(url).orEmpty()
                            } catch (_: Throwable) {
                                ""
                            }
                        }
                        safeReply.success(header)
                    }

                    else -> {
                        safeReply.notImplemented()
                    }
                }
            } catch (e: Throwable) {
                Log.e(tag, "Error in method ${call.method}", e)
                MihonBreadcrumb.mark(
                    "$method FAILED ${e.javaClass.simpleName}: ${e.message ?: "no message"}"
                )
                safeReply.error("METHOD_ERROR", e.message ?: e.toString())
            } finally {
                if (trackBreadcrumb) {
                    MihonBreadcrumb.mark(
                        "$method end ${android.os.SystemClock.elapsedRealtime() - startedAt}ms"
                    )
                }
            }
        }
    }

    @Volatile
    private var handlerCacheEpoch = -1L

    /// Drops memoized payloads after an install/uninstall/upgrade so stale
    /// filters, details, and chapter memos from an older extension version
    /// cannot survive into the new one.
    private fun invalidateCachesIfStale() {
        val epoch = manager.cacheEpoch
        if (epoch == handlerCacheEpoch) return
        filtersCache.clear()
        memoCache.clear()
        resolvedPageUrlCache.clear()
        updateCoordinator.clearCache(clearInFlight = true)
        handlerCacheEpoch = epoch
    }

    private fun mergeCookieHeaders(existing: String, incoming: String): String {
        if (existing.isBlank()) return incoming
        if (incoming.isBlank()) return existing
        val merged = LinkedHashMap<String, String>()
        for (raw in listOf(existing, incoming)) {
            for (part in raw.split(';')) {
                val trimmed = part.trim()
                val eq = trimmed.indexOf('=')
                if (eq > 0) {
                    val name = trimmed.substring(0, eq).trim().lowercase()
                    if (name.isNotEmpty()) merged[name] = trimmed
                }
            }
        }
        return merged.values.joinToString("; ")
    }

    /// An empty shelf carries the reason it is empty. The Dart side turns
    /// `error` into a real message instead of "No titles found from X".
    private fun emptyPage(error: String? = null): Map<String, Any?> {
        val payload = mutableMapOf<String, Any?>(
            "entries" to emptyList<Any>(),
            "hasMore" to false,
        )
        if (error != null) payload["error"] = error
        return payload
    }

    private fun pagePayload(page: MangasPage, sourceId: Long): Map<String, Any?> = mapOf(
        "entries" to page.mangas.map { serializeManga(it, sourceId) },
        "hasMore" to page.hasNextPage,
    )

    private fun failedPage(e: Throwable): Map<String, Any?> = emptyPage(describeError(e))

    /** `<Type>: <message>` - a null message (common for LinkageError) still
     *  names the failure class, which is the useful half. */
    private fun describeError(e: Throwable): String {
        val name = e.javaClass.simpleName.ifEmpty { e.javaClass.name }
        val message = e.message?.trim()
        return if (message.isNullOrEmpty()) name else "$name: $message"
    }

    private fun getSourceId(call: MethodCall): Long {
        val raw = call.argument<Any>("sourceId")
        return when (raw) {
            is Number -> raw.toLong()
            is String -> {
                val clean = if (raw.startsWith("mihon_")) raw.substring(6) else raw
                clean.toLongOrNull() ?: 0L
            }
            else -> 0L
        }
    }

    /**
     * The User-Agent an extension's own requests carry. Cloudflare binds
     * `cf_clearance` to the UA that minted it, so a solver run on behalf of a
     * source must spoof exactly this string - NetworkHelper's Android UA is a
     * different browser than the desktop UA HttpSource injects.
     */
    private fun sourceUserAgent(sourceId: Long): String? {
        if (sourceId <= 0L) return null
        return try {
            (manager.getSource(sourceId) as? HttpSource)
                ?.headers
                ?.get("User-Agent")
                ?.takeIf { it.isNotBlank() }
        } catch (e: Throwable) {
            Log.w(tag, "Could not resolve UA for source $sourceId: ${e.message}")
            null
        }
    }

    private suspend fun fetchOrGetMangaUpdate(
        source: Source,
        sourceId: Long,
        mangaUrl: String,
        memoStr: String?,
        title: String? = null,
        fetchDetails: Boolean = true,
        fetchChapters: Boolean = true,
    ): MangaUpdateCoordinator.MangaUpdateOutcome {
        invalidateCachesIfStale()
        return updateCoordinator.fetchOrGetMangaUpdate(
            source = source,
            sourceId = sourceId,
            mangaUrl = mangaUrl,
            memoStr = memoStr,
            title = title,
            fetchDetails = fetchDetails,
            fetchChapters = fetchChapters,
        )
    }

    private fun serializeManga(manga: SManga, sourceId: Long): Map<String, Any?> {
        if (manga.memo.isNotEmpty()) {
            memoCache[memoKey(sourceId, "manga", manga.url)] = manga.memo
        }
        return mapOf(
            "url" to manga.url,
            "title" to manga.title,
            "author" to (manga.author ?: ""),
            "artist" to (manga.artist ?: ""),
            "description" to (manga.description ?: ""),
            "genre" to (manga.genre ?: ""),
            "status" to manga.status,
            "thumbnail_url" to (manga.thumbnail_url ?: ""),
            "sourceId" to sourceId.toString(),
            "memo" to if (manga.memo.isEmpty()) null else manga.memo.toString()
        )
    }

    private fun serializeChapter(chapter: SChapter, sourceId: Long): Map<String, Any?> {
        if (chapter.memo.isNotEmpty()) {
            memoCache[memoKey(sourceId, "chapter", chapter.url)] = chapter.memo
        }
        return mapOf(
            "url" to chapter.url,
            "name" to chapter.name,
            "date_upload" to chapter.date_upload,
            "chapter_number" to chapter.chapter_number,
            "scanlator" to (chapter.scanlator ?: ""),
            "memo" to if (chapter.memo.isEmpty()) null else chapter.memo.toString()
        )
    }

    /** `imageUrl ?: page.url` is the LAST resort when eager resolution was
     *  requested; when [preserveNullImageUrl] is true (`lazy: true`), a null
     *  `imageUrl` is preserved so Dart can resolve it on demand via
     *  `resolvePageUrl`. */
    private fun serializePage(
        page: Page,
        preserveNullImageUrl: Boolean = false,
    ): Map<String, Any?> {
        return mapOf(
            "index" to page.index,
            "url" to page.url,
            "imageUrl" to if (preserveNullImageUrl) page.imageUrl else (page.imageUrl ?: page.url)
        )
    }

    /**
     * Releases host resources when the Flutter engine detaches (MainActivity
     * onDestroy). Cancels the coroutine scope and drops any pending main-thread
     * reply callbacks so a torn-down engine can never receive a stale reply.
     */
    fun dispose() {
        imageCache.cancelFetches()
        scope.cancel()
        mainHandler.removeCallbacksAndMessages(null)
    }

    companion object {
        private val GENRE_CONTAINER_RE = Regex(
            "(?:genre|tag|theme|categor|demographic|subgenre|género|gênero|generi|genere|thème|catégorie|categoría|categoria|etiqueta|ジャンル|タグ|장르|태그|类型|标签|分类|жанр|тег)",
            RegexOption.IGNORE_CASE,
        )
        private val LAZY_PROMPT_RE = Regex(
            "(?:press|tap|click).{0,24}reset|(?:reset|refresh|reload).{0,32}(?:genre|tag|filter)|loading\\s+(?:genres?|tags?)|(?:no|failed\\s+to\\s+load)\\s+(?:genres?|tags?)",
            RegexOption.IGNORE_CASE,
        )
        private val PLACEHOLDER_LABELS = setOf(
            "", "all", "any", "none", "default", "reset", "refresh", "loading", "loading...",
            "no genres", "no tags", "ignore", "-", "--", "---",
        )

        /**
         * Returns `false` when [serialized] is empty or carries an unpopulated
         * lazy-loaded genre group / "Press 'Reset' to show genres" prompt so
         * the next `getFilters` call can pick up asynchronously loaded genres.
         */
        @JvmStatic
        fun shouldCacheSerializedFilters(serialized: List<Map<String, Any?>>): Boolean {
            if (serialized.isEmpty()) return false
            return !hasLazyUnloadedGenres(serialized)
        }

        private fun hasLazyUnloadedGenres(items: List<Map<String, Any?>>): Boolean {
            for (item in items) {
                val type = (item["type"] as? String)?.lowercase().orEmpty()
                val name = (item["name"] as? String)?.trim().orEmpty()
                if (type == "header" && LAZY_PROMPT_RE.containsMatchIn(name)) {
                    return true
                }
                if (type == "group") {
                    @Suppress("UNCHECKED_CAST")
                    val children = (item["items"] as? List<*>)
                        ?.mapNotNull { it as? Map<String, Any?> }
                        ?: emptyList()
                    if (GENRE_CONTAINER_RE.containsMatchIn(name)) {
                        if (children.isEmpty() || !groupHasRealGenreLabels(children)) {
                            return true
                        }
                    } else if (hasLazyUnloadedGenres(children)) {
                        return true
                    }
                }
            }
            return false
        }

        private fun groupHasRealGenreLabels(children: List<Map<String, Any?>>): Boolean {
            for (child in children) {
                val type = (child["type"] as? String)?.lowercase().orEmpty()
                val name = (child["name"] as? String)?.trim().orEmpty()
                if (type == "checkbox" || type == "tristate") {
                    val lower = name.lowercase()
                    if (lower.isNotEmpty() &&
                        !PLACEHOLDER_LABELS.contains(lower) &&
                        !LAZY_PROMPT_RE.containsMatchIn(name)
                    ) {
                        return true
                    }
                } else if (type == "group") {
                    @Suppress("UNCHECKED_CAST")
                    val nested = (child["items"] as? List<*>)
                        ?.mapNotNull { it as? Map<String, Any?> }
                        ?: emptyList()
                    if (groupHasRealGenreLabels(nested)) return true
                }
            }
            return false
        }
    }
}
