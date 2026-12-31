package app.koma.reader.mihon

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class NativeImageCacheTest {
    private lateinit var tempDir: File

    @Before
    fun setUp() {
        tempDir = Files.createTempDirectory("koma_native_img_cache_test").toFile()
    }

    @After
    fun tearDown() {
        tempDir.deleteRecursively()
    }

    private fun stubClient(handler: (Request) -> ByteArray): OkHttpClient {
        return OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    val req = chain.request()
                    val payload = handler(req)
                    Response.Builder()
                        .request(req)
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(payload.toResponseBody("image/jpeg".toMediaType()))
                        .build()
                },
            )
            .build()
    }

    @Test
    fun deduplicatesConcurrentFetchesAndReusesCachedFile() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val networkHits = AtomicInteger(0)
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val payload = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 1, 2, 3, 4)

        val client = stubClient {
            networkHits.incrementAndGet()
            started.countDown()
            release.await(3, TimeUnit.SECONDS)
            payload
        }
        val url = "https://cdn.example.com/page-1.jpg"
        val req = Request.Builder().url(url).build()

        val first = async(Dispatchers.Default) {
            cache.fetchToFile(sourceId = 42L, url = url, pool = "reader", client = client, request = req)
        }
        assertTrue(started.await(2, TimeUnit.SECONDS))
        val second = async(Dispatchers.Default) {
            cache.fetchToFile(sourceId = 42L, url = url, pool = "reader", client = client, request = req)
        }
        delay(50)
        release.countDown()

        val files = awaitAll(first, second)
        assertEquals(1, networkHits.get())
        assertEquals(files[0].absolutePath, files[1].absolutePath)
        assertArrayEquals(payload, files[0].readBytes())

        // Subsequent non-forced fetch hits disk cache with zero network calls.
        val cached = cache.fetchToFile(
            sourceId = 42L,
            url = url,
            pool = "reader",
            client = client,
            request = req,
        )
        assertEquals(1, networkHits.get())
        assertEquals(files[0].absolutePath, cached.absolutePath)
    }

    @Test
    fun forceRefreshBypassesCacheAndReplacesAtomically() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val hits = AtomicInteger(0)
        val client = stubClient {
            val n = hits.incrementAndGet()
            byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte()) + "version-$n".toByteArray()
        }
        val url = "https://cdn.example.com/retry.jpg"
        val req = Request.Builder().url(url).build()

        val first = cache.fetchToFile(7L, url, "reader", client, req)
        assertTrue(first.readBytes().decodeToString().endsWith("version-1"))
        assertEquals(1, hits.get())

        val refreshed = cache.fetchToFile(7L, url, "reader", client, req, forceRefresh = true)
        assertTrue(refreshed.readBytes().decodeToString().endsWith("version-2"))
        assertEquals(2, hits.get())
    }

    @Test
    fun lruEvictionTrimsOldestFilesFirstAndTracksTotalBytes() = runBlocking {
        val cache = NativeImageCache(
            cacheRoot = tempDir,
            coverMaxBytes = 25L,
            readerMaxBytes = 25L,
            evictEveryNWrites = 100,
        )
        val readerDir = cache.poolDir("reader")
        val f1 = File(readerDir, "oldest").apply {
            writeBytes(ByteArray(15) { 1 })
            setLastModified(1_000L)
        }
        val f2 = File(readerDir, "middle").apply {
            writeBytes(ByteArray(15) { 2 })
            setLastModified(2_000L)
        }
        val f3 = File(readerDir, "newest").apply {
            writeBytes(ByteArray(10) { 3 })
            setLastModified(3_000L)
        }
        val coverFile = File(cache.poolDir("cover"), "c1").apply {
            writeBytes(ByteArray(8) { 4 })
        }

        assertEquals(48L, cache.totalCacheBytes())
        cache.trimPool("reader")

        assertFalse("Oldest file should be evicted first", f1.exists())
        assertTrue(f2.exists())
        assertTrue(f3.exists())
        assertTrue(coverFile.exists())
        assertEquals(33L, cache.totalCacheBytes())

        cache.clearAll()
        assertEquals(0L, cache.totalCacheBytes())
    }

    @Test
    fun cancelFetchesCancelsOnlyMatchingTag() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val entered = CountDownLatch(1)
        val client = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    entered.countDown()
                    val deadline = System.currentTimeMillis() + 3_000L
                    while (!chain.call().isCanceled() && System.currentTimeMillis() < deadline) {
                        Thread.sleep(15)
                    }
                    if (chain.call().isCanceled()) {
                        throw IOException("Canceled")
                    }
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(byteArrayOf(1, 2, 3).toResponseBody("image/jpeg".toMediaType()))
                        .build()
                },
            )
            .build()

        val req = Request.Builder().url("https://cdn.example.com/slow.jpg").build()
        val job = async(Dispatchers.Default) {
            runCatching {
                cache.fetchToFile(
                    sourceId = 9L,
                    url = "https://cdn.example.com/slow.jpg",
                    pool = "reader",
                    client = client,
                    request = req,
                    tag = "ch_1",
                )
            }
        }
        assertTrue(entered.await(2, TimeUnit.SECONDS))
        cache.cancelFetches(tag = "other_ch")
        delay(40)
        assertFalse(job.isCompleted)

        cache.cancelFetches(tag = "ch_1")
        val outcome = job.await()
        assertTrue(outcome.isFailure)
    }

    @Test
    fun cancelFetchesPreservesSharedDeduplicatedFetchForOtherTag() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val payload = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 9, 8, 7, 6)

        val client = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    entered.countDown()
                    release.await(3, TimeUnit.SECONDS)
                    if (chain.call().isCanceled()) {
                        throw IOException("Canceled")
                    }
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(payload.toResponseBody("image/jpeg".toMediaType()))
                        .build()
                },
            )
            .build()

        val url = "https://cdn.example.com/shared.jpg"
        val req = Request.Builder().url(url).build()

        val jobA = async(Dispatchers.Default) {
            cache.fetchToFile(1L, url, "reader", client, req, tag = "tagA")
        }
        assertTrue(entered.await(2, TimeUnit.SECONDS))
        val jobB = async(Dispatchers.Default) {
            cache.fetchToFile(1L, url, "reader", client, req, tag = "tagB")
        }
        delay(50)

        // Cancelling tagA must NOT abort the fetch while tagB is still awaiting it.
        cache.cancelFetches(tag = "tagA")
        delay(30)
        release.countDown()

        val files = awaitAll(jobA, jobB)
        assertArrayEquals(payload, files[1].readBytes())
    }

    @Test
    fun cancelFetchesExceptCancelsAbandonedUrlsAndPreservesActiveWindow() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val entered = CountDownLatch(3)
        val release = CountDownLatch(1)
        val payload = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 4, 3, 2, 1)

        val client = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    entered.countDown()
                    val deadline = System.currentTimeMillis() + 3_000L
                    while (!chain.call().isCanceled() &&
                        !release.await(15, TimeUnit.MILLISECONDS) &&
                        System.currentTimeMillis() < deadline
                    ) {
                        // wait for cancel or release
                    }
                    if (chain.call().isCanceled()) {
                        throw IOException("Canceled")
                    }
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(payload.toResponseBody("image/jpeg".toMediaType()))
                        .build()
                },
            )
            .build()

        val urlOld1 = "https://cdn.example.com/p1.jpg"
        val urlOld2 = "https://cdn.example.com/p2.jpg"
        val urlKeep = "https://cdn.example.com/p30.jpg"

        val jobOld1 = async(Dispatchers.Default) {
            runCatching {
                cache.fetchToFile(1L, urlOld1, "reader", client, Request.Builder().url(urlOld1).build(), tag = "ch_1")
            }
        }
        val jobOld2 = async(Dispatchers.Default) {
            runCatching {
                cache.fetchToFile(1L, urlOld2, "reader", client, Request.Builder().url(urlOld2).build(), tag = "ch_1")
            }
        }
        val jobKeep = async(Dispatchers.Default) {
            runCatching {
                cache.fetchToFile(1L, urlKeep, "reader", client, Request.Builder().url(urlKeep).build(), tag = "ch_1")
            }
        }

        assertTrue(entered.await(2, TimeUnit.SECONDS))
        cache.cancelFetchesExcept(tag = "ch_1", keepUrls = setOf(urlKeep))
        delay(50)
        release.countDown()

        assertTrue("Abandoned p1 should be canceled on scrub", jobOld1.await().isFailure)
        assertTrue("Abandoned p2 should be canceled on scrub", jobOld2.await().isFailure)
        val kept = jobKeep.await()
        assertTrue("Active window page p30 must survive scrub cancel", kept.isSuccess)
        assertArrayEquals(payload, kept.getOrThrow().readBytes())
    }

    @Test
    fun poolCacheBytesAndClearPoolAreIsolatedAndTrimSkipsFreshTmp() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val validJpeg = ByteArray(64) { i ->
            when (i) {
                0, 2 -> 0xFF.toByte()
                1 -> 0xD8.toByte()
                else -> 1
            }
        }
        val client = stubClient { validJpeg }
        cache.fetchToFile(1L, "https://cdn.example.com/c.jpg", "cover", client, Request.Builder().url("https://cdn.example.com/c.jpg").build())
        cache.fetchToFile(1L, "https://cdn.example.com/r.jpg", "reader", client, Request.Builder().url("https://cdn.example.com/r.jpg").build())

        assertEquals(64L, cache.poolCacheBytes("cover"))
        assertEquals(64L, cache.poolCacheBytes("reader"))

        cache.clearPool("cover")
        assertEquals(0L, cache.poolCacheBytes("cover"))
        assertEquals(64L, cache.poolCacheBytes("reader"))

        val freshTmp = File(cache.poolDir("reader"), "inprogress.123.tmp").apply {
            writeBytes(ByteArray(200) { 2 })
        }
        NativeImageCache.trimDirectoryLru(cache.poolDir("reader"), maxBytes = 10L)
        assertTrue("Fresh .tmp file must not be evicted by LRU trim", freshTmp.exists())
    }

    @Test
    fun concurrentSameTagAttachDetachPreservesCancelHandle() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)

        val client = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    entered.countDown()
                    release.await(3, TimeUnit.SECONDS)
                    if (chain.call().isCanceled()) {
                        throw IOException("Canceled")
                    }
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(byteArrayOf(1, 2, 3).toResponseBody("image/jpeg".toMediaType()))
                        .build()
                },
            )
            .build()

        val url = "https://cdn.example.com/tag-race.jpg"
        val req = Request.Builder().url(url).build()

        val holder = async(Dispatchers.Default) {
            runCatching { cache.fetchToFile(1L, url, "reader", client, req, tag = "shared") }
        }
        assertTrue(entered.await(2, TimeUnit.SECONDS))

        // Hammer attach/detach on the same tag across threads while holder stays live.
        val churn = List(20) {
            async(Dispatchers.Default) {
                val j = async(Dispatchers.Default) {
                    runCatching { cache.fetchToFile(1L, url, "reader", client, req, tag = "shared") }
                }
                delay(2)
                j.cancel()
            }
        }
        churn.awaitAll()
        delay(20)

        // The live holder's tag handle must still cancel the underlying OkHttp call.
        cache.cancelFetches(tag = "shared")
        release.countDown()

        val result = holder.await()
        assertTrue("Expected holder fetch to be canceled", result.isFailure)
    }

    @Test
    fun setsNoStoreCacheControlAndRejectsNonImagePayloads() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        var seenNoStore = false
        val htmlClient = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    seenNoStore = chain.request().cacheControl.noStore
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body("<html>Just a moment...</html>".toResponseBody("text/html".toMediaType()))
                        .build()
                },
            )
            .build()

        val url = "https://cdn.example.com/cf-blocked.jpg"
        val req = Request.Builder().url(url).build()
        val outcome = runCatching { cache.fetchToFile(1L, url, "reader", htmlClient, req) }
        assertTrue(seenNoStore)
        assertTrue(outcome.isFailure)
        assertFalse(cache.cacheFileFor(1L, "reader", url).exists())

        // Even with image/jpeg Content-Type, invalid magic bytes must fail.
        val disguisedClient = stubClient { "{\"error\":\"blocked\"}".toByteArray() }
        val disguisedUrl = "https://cdn.example.com/disguised.jpg"
        val disguisedOutcome = runCatching {
            cache.fetchToFile(1L, disguisedUrl, "reader", disguisedClient, Request.Builder().url(disguisedUrl).build())
        }
        assertTrue(disguisedOutcome.isFailure)
        assertFalse(cache.cacheFileFor(1L, "reader", disguisedUrl).exists())
    }

    @Test
    fun recognizesAllSupportedImageMagicHeaders() {
        fun check(vararg bytes: Int): Boolean {
            val arr = ByteArray(bytes.size) { bytes[it].toByte() }
            return NativeImageCache.isSupportedImageHeader(arr, arr.size)
        }
        assertTrue(check(0xFF, 0xD8, 0xFF, 0xE0)) // JPEG
        assertTrue(check(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A)) // PNG
        assertTrue(check(0x47, 0x49, 0x46, 0x38, 0x39, 0x61)) // GIF
        assertTrue(check(0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50)) // WebP
        assertTrue(check(0x42, 0x4D, 0, 0)) // BMP
        assertTrue(check(0, 0, 0, 0x1C, 0x66, 0x74, 0x79, 0x70, 'a'.code, 'v'.code, 'i'.code, 'f'.code)) // AVIF
        assertTrue(check(0xFF, 0x0A)) // JXL codestream
        assertTrue(check(0, 0, 0, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A)) // JXL container
        assertFalse(check('<'.code, 'h'.code, 't'.code, 'm'.code))
        assertFalse(check('{'.code, '"'.code, 'a'.code))
    }

    @Test
    fun peekCachedFileReturnsWarmEntryAndThrottlesMtimeTouches() {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val url = "https://cdn.example.com/warm-peek.jpg"
        assertEquals(null, cache.peekCachedFile(7L, "reader", url))

        val target = cache.cacheFileFor(7L, "reader", url)
        target.writeBytes(ByteArray(0))
        assertEquals(null, cache.peekCachedFile(7L, "reader", url))

        target.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 1))
        val recentMtime = System.currentTimeMillis() - 5_000L
        target.setLastModified(recentMtime)
        val roundedRecent = target.lastModified()

        val hit1 = cache.peekCachedFile(7L, "reader", url)
        assertEquals(target.absolutePath, hit1?.absolutePath)
        assertEquals(
            "Recent cache hit should not rewrite mtime within 60s throttle window",
            roundedRecent,
            target.lastModified(),
        )

        val staleMtime = System.currentTimeMillis() - 120_000L
        target.setLastModified(staleMtime)
        val hit2 = cache.peekCachedFile(7L, "reader", url)
        assertEquals(target.absolutePath, hit2?.absolutePath)
        assertTrue(
            "Stale cache hit (>60s) should refresh mtime for LRU ordering",
            target.lastModified() > staleMtime,
        )
    }
}
