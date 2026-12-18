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
        val payload = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 3, 4)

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
            "version-$n".toByteArray()
        }
        val url = "https://cdn.example.com/retry.jpg"
        val req = Request.Builder().url(url).build()

        val first = cache.fetchToFile(7L, url, "reader", client, req)
        assertEquals("version-1", first.readText())
        assertEquals(1, hits.get())

        val refreshed = cache.fetchToFile(7L, url, "reader", client, req, forceRefresh = true)
        assertEquals("version-2", refreshed.readText())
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
        val payload = byteArrayOf(9, 8, 7, 6)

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
    fun poolCacheBytesAndClearPoolAreIsolatedAndTrimSkipsFreshTmp() = runBlocking {
        val cache = NativeImageCache(cacheRoot = tempDir)
        val client = stubClient { ByteArray(64) { 1 } }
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
}
