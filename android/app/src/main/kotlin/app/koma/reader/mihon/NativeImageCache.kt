package app.koma.reader.mihon

import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.CacheControl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.coroutineContext

/**
 * Disk-backed native image cache for Kotlin OkHttp fetches (covers, reader
 * pages, and sliced tall-strip tiles).
 *
 * - Deduplicates concurrent fetches for the same `(sourceId, pool, url)` via
 *   [inFlight] (Mihon's `DeDupeConcurrentRequests` pattern).
 * - Streams response bodies directly into atomic `.tmp` files before renaming
 *   so Flutter never reads a partially written image.
 * - Tracks active OkHttp [Call]s by optional [tag] so fast chapter switches
 *   and slider scrubs can cancel abandoned downloads immediately.
 * - Enforces bounded LRU caps per pool lazily to avoid scanning flash storage
 *   on every page write.
 */
class NativeImageCache(
    private val cacheRoot: File,
    private val coverMaxBytes: Long = 150L * 1024 * 1024,
    private val readerMaxBytes: Long = 250L * 1024 * 1024,
    private val tilesMaxBytes: Long = 100L * 1024 * 1024,
    private val evictEveryNWrites: Int = 40,
) {
    private class InFlightFetch(
        val url: String,
        val deferred: CompletableDeferred<File>,
    ) {
        val callRef = AtomicReference<Call?>(null)
        // Reference-counted per tag so two callers sharing the same
        // (sourceId, pool, url, tag) do not strip each other's cancel handle
        // when one exits early. Guarded by [tagLock].
        val tagCounts = HashMap<String, Int>()
    }

    private val inFlight = ConcurrentHashMap<String, InFlightFetch>()
    private val tagLock = Any()
    private val activeFetchesByTag = HashMap<String, MutableSet<InFlightFetch>>()
    private val writeCounters = ConcurrentHashMap<String, AtomicInteger>()
    private val trimmingPools = ConcurrentHashMap<String, AtomicBoolean>()
    private val cacheScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private fun normalizePool(pool: String): String = when (pool.lowercase()) {
        "cover" -> "cover"
        "tiles" -> "tiles"
        else -> "reader"
    }

    fun poolDir(pool: String): File {
        val safePool = when (pool.lowercase()) {
            "cover" -> "koma_native_cover_cache"
            "tiles" -> "koma_tiles"
            else -> "koma_native_reader_cache"
        }
        return File(cacheRoot, safePool).apply { if (!exists()) mkdirs() }
    }

    fun cacheFileFor(sourceId: Long?, pool: String, url: String): File {
        val key = "${sourceId ?: 0L}|$url"
        return File(poolDir(pool), sha256Hex(key))
    }

    /**
     * Fast-path disk cache lookup without building an OkHttp [Request] or
     * resolving extension headers. Throttles `setLastModified` touches to once
     * per minute so rapid page re-reads avoid flash metadata churn.
     */
    fun peekCachedFile(sourceId: Long?, pool: String, url: String): File? {
        val target = cacheFileFor(sourceId, pool, url)
        if (!target.exists() || target.length() <= 0L) return null
        val now = System.currentTimeMillis()
        if (now - target.lastModified() >= MTIME_TOUCH_INTERVAL_MS) {
            target.setLastModified(now)
        }
        return target
    }

    /**
     * Fetches [url] via [client] + [request] into a disk file under [pool],
     * deduplicating concurrent callers and returning the cached file path.
     */
    suspend fun fetchToFile(
        sourceId: Long?,
        url: String,
        pool: String,
        client: OkHttpClient,
        request: Request,
        forceRefresh: Boolean = false,
        tag: String? = null,
    ): File {
        if (!forceRefresh) {
            peekCachedFile(sourceId, pool, url)?.let { return it }
        }
        val target = cacheFileFor(sourceId, pool, url)

        val dedupeKey = "${sourceId ?: 0L}|$pool|$url"
        val tagKey = tag ?: DEFAULT_TAG
        if (!forceRefresh) {
            inFlight[dedupeKey]?.let { existing ->
                attachTag(existing, tagKey)
                return try {
                    existing.deferred.await()
                } finally {
                    detachTag(existing, tagKey)
                }
            }
        }

        val entry = InFlightFetch(url, CompletableDeferred())
        val winner = if (forceRefresh) {
            val superseded = inFlight.put(dedupeKey, entry)
            if (superseded != null) {
                runCatching { superseded.callRef.get()?.cancel() }
            }
            entry
        } else {
            inFlight.putIfAbsent(dedupeKey, entry) ?: entry
        }
        if (winner !== entry) {
            attachTag(winner, tagKey)
            return try {
                winner.deferred.await()
            } finally {
                detachTag(winner, tagKey, cancelIfOrphaned = true)
            }
        }

        attachTag(entry, tagKey)
        // Execute download on the independent cacheScope so a leader caller's
        // timeout does not abort deduplicated followers that are still awaiting
        // the same image.
        cacheScope.launch {
            try {
                val result = downloadAtomically(
                    target = target,
                    client = client,
                    request = request,
                    pool = pool,
                    entry = entry,
                )
                entry.deferred.complete(result)
            } catch (t: Throwable) {
                entry.deferred.completeExceptionally(t)
            } finally {
                inFlight.remove(dedupeKey, entry)
            }
        }
        return try {
            entry.deferred.await()
        } finally {
            detachTag(entry, tagKey, cancelIfOrphaned = true)
        }
    }

    private fun attachTag(entry: InFlightFetch, tagKey: String) {
        synchronized(tagLock) {
            entry.tagCounts[tagKey] = (entry.tagCounts[tagKey] ?: 0) + 1
            activeFetchesByTag.getOrPut(tagKey) { mutableSetOf() }.add(entry)
        }
    }

    private fun detachTag(entry: InFlightFetch, tagKey: String, cancelIfOrphaned: Boolean = false) {
        var orphanCall: Call? = null
        synchronized(tagLock) {
            val current = entry.tagCounts[tagKey] ?: return
            if (current <= 1) {
                entry.tagCounts.remove(tagKey)
                val bucket = activeFetchesByTag[tagKey]
                if (bucket != null) {
                    bucket.remove(entry)
                    if (bucket.isEmpty()) {
                        activeFetchesByTag.remove(tagKey)
                    }
                }
            } else {
                entry.tagCounts[tagKey] = current - 1
            }
            if (cancelIfOrphaned && entry.tagCounts.isEmpty() && !entry.deferred.isCompleted) {
                orphanCall = entry.callRef.get()
            }
        }
        orphanCall?.let { runCatching { it.cancel() } }
    }

    private suspend fun downloadAtomically(
        target: File,
        client: OkHttpClient,
        request: Request,
        pool: String,
        entry: InFlightFetch,
    ): File {
        val parent = target.parentFile
        if (parent != null && !parent.exists()) parent.mkdirs()

        val noStoreRequest = request.newBuilder()
            .cacheControl(NO_STORE_CACHE_CONTROL)
            .build()
        val call = client.newCall(noStoreRequest)
        entry.callRef.set(call)
        val shouldCancel = synchronized(tagLock) { entry.tagCounts.isEmpty() }
        if (shouldCancel) {
            // Cancelled before the call was constructed.
            call.cancel()
        }

        val tmp = File(
            parent,
            "${target.name}.${System.nanoTime()}.tmp",
        )
        val cancelHook = coroutineContext[Job]?.invokeOnCompletion { cause ->
            if (cause != null) {
                runCatching { call.cancel() }
            }
        }
        try {
            // Cancellable OkHttp enqueue so timeouts/cancellations abort DNS,
            // connect, TTFB, and body streaming immediately.
            call.await().use { response ->
                if (!response.isSuccessful) {
                    throw IOException("HTTP ${response.code} fetching image")
                }
                val contentType = response.header("Content-Type")
                    ?.substringBefore(';')
                    ?.trim()
                    ?.lowercase()
                    .orEmpty()
                if (contentType.startsWith("text/") ||
                    contentType == "application/json" ||
                    contentType == "application/xml"
                ) {
                    throw IOException("Invalid image Content-Type: $contentType")
                }
                val body = response.body
                val header = ByteArray(16)
                var headerLen = 0
                var written = 0L
                body.byteStream().use { input ->
                    FileOutputStream(tmp).use { output ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            coroutineContext.ensureActive()
                            val read = input.read(buffer)
                            if (read <= 0) break
                            if (headerLen < header.size) {
                                val toCopy = minOf(read, header.size - headerLen)
                                System.arraycopy(buffer, 0, header, headerLen, toCopy)
                                headerLen += toCopy
                            }
                            output.write(buffer, 0, read)
                            written += read
                        }
                        output.flush()
                    }
                }
                if (written <= 0L) {
                    throw IOException("Empty image response")
                }
                if (!isSupportedImageHeader(header, headerLen)) {
                    throw IOException("Invalid image data (non-image payload)")
                }
            }
            // Atomic replace on POSIX/Android without deleting target first.
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            target.setLastModified(System.currentTimeMillis())

            val normPool = normalizePool(pool)
            val counter = writeCounters.computeIfAbsent(normPool) { AtomicInteger(0) }
            if (counter.incrementAndGet() % evictEveryNWrites == 0) {
                scheduleAsyncTrim(normPool)
            }
            return target
        } catch (t: Throwable) {
            runCatching { if (tmp.exists()) tmp.delete() }
            throw t
        } finally {
            cancelHook?.dispose()
            entry.callRef.set(null)
        }
    }

    private fun scheduleAsyncTrim(pool: String) {
        val guard = trimmingPools.computeIfAbsent(pool) { AtomicBoolean(false) }
        if (!guard.compareAndSet(false, true)) return
        cacheScope.launch {
            try {
                trimPool(pool)
            } finally {
                guard.set(false)
            }
        }
    }

    /** Cancels active OkHttp image downloads matching [tag], or all when null. */
    fun cancelFetches(tag: String? = null) {
        val toCancel = mutableListOf<Call>()
        synchronized(tagLock) {
            if (tag == null) {
                for (set in activeFetchesByTag.values) {
                    for (entry in set) {
                        entry.tagCounts.clear()
                        entry.callRef.get()?.let(toCancel::add)
                    }
                }
                activeFetchesByTag.clear()
            } else {
                val bucket = activeFetchesByTag.remove(tag) ?: return
                for (entry in bucket) {
                    entry.tagCounts.remove(tag)
                    // Only cancel the underlying OkHttp call if no other caller tag
                    // is still awaiting this deduplicated fetch.
                    if (entry.tagCounts.isEmpty()) {
                        entry.callRef.get()?.let(toCancel::add)
                    }
                }
            }
        }
        for (call in toCancel) {
            runCatching { call.cancel() }
        }
    }

    /**
     * Cancels active OkHttp downloads tagged with [tag] whose URL is NOT in
     * [keepUrls] (Mihon `HttpPageLoader.onPageSelected` rolling-window scrub
     * cancellation). Keeps shared fetches alive if another tag still awaits
     * them, and never touches calls inside [keepUrls].
     */
    fun cancelFetchesExcept(tag: String, keepUrls: Set<String>) {
        val toCancel = mutableListOf<Call>()
        synchronized(tagLock) {
            val bucket = activeFetchesByTag[tag] ?: return
            val iter = bucket.iterator()
            while (iter.hasNext()) {
                val entry = iter.next()
                if (entry.url in keepUrls) continue
                iter.remove()
                entry.tagCounts.remove(tag)
                if (entry.tagCounts.isEmpty()) {
                    entry.callRef.get()?.let(toCancel::add)
                }
            }
            if (bucket.isEmpty()) {
                activeFetchesByTag.remove(tag)
            }
        }
        for (call in toCancel) {
            runCatching { call.cancel() }
        }
    }

    fun trimPool(pool: String) {
        val dir = poolDir(pool)
        val maxBytes = when (pool.lowercase()) {
            "cover" -> coverMaxBytes
            "tiles" -> tilesMaxBytes
            else -> readerMaxBytes
        }
        trimDirectoryLru(dir, maxBytes)
    }

    fun poolCacheBytes(pool: String): Long {
        val dir = File(
            cacheRoot,
            when (pool.lowercase()) {
                "cover" -> "koma_native_cover_cache"
                "tiles" -> "koma_tiles"
                else -> "koma_native_reader_cache"
            },
        )
        return directoryBytes(dir)
    }

    fun totalCacheBytes(): Long =
        poolCacheBytes("cover") + poolCacheBytes("reader") + poolCacheBytes("tiles")

    fun clearPool(pool: String) {
        val dir = File(
            cacheRoot,
            when (pool.lowercase()) {
                "cover" -> "koma_native_cover_cache"
                "tiles" -> "koma_tiles"
                else -> "koma_native_reader_cache"
            },
        )
        deleteChildren(dir)
    }

    fun clearAll() {
        clearPool("cover")
        clearPool("reader")
        clearPool("tiles")
    }

    companion object {
        private const val DEFAULT_TAG = "__default__"
        private const val MTIME_TOUCH_INTERVAL_MS = 60_000L
        internal val NO_STORE_CACHE_CONTROL: CacheControl =
            CacheControl.Builder().noStore().build()

        internal fun isSupportedImageHeader(header: ByteArray, length: Int): Boolean {
            if (length < 2) return false
            fun u(i: Int): Int = header[i].toInt() and 0xFF
            // JPEG: FF D8 FF
            if (length >= 3 && u(0) == 0xFF && u(1) == 0xD8 && u(2) == 0xFF) return true
            // PNG: 89 50 4E 47
            if (length >= 4 && u(0) == 0x89 && u(1) == 0x50 && u(2) == 0x4E && u(3) == 0x47) return true
            // GIF: GIF8 (47 49 46 38)
            if (length >= 4 && u(0) == 0x47 && u(1) == 0x49 && u(2) == 0x46 && u(3) == 0x38) return true
            // WebP: RIFF....WEBP
            if (length >= 12 &&
                u(0) == 0x52 && u(1) == 0x49 && u(2) == 0x46 && u(3) == 0x46 &&
                u(8) == 0x57 && u(9) == 0x45 && u(10) == 0x42 && u(11) == 0x50
            ) {
                return true
            }
            // BMP: BM (42 4D)
            if (u(0) == 0x42 && u(1) == 0x4D) return true
            // AVIF / HEIF: ....ftyp<brand>
            if (length >= 12 &&
                u(4) == 0x66 && u(5) == 0x74 && u(6) == 0x79 && u(7) == 0x70
            ) {
                val brand = String(header, 8, 4, Charsets.US_ASCII)
                if (brand in setOf("avif", "avis", "heic", "heix", "hevc", "mif1", "msf1")) {
                    return true
                }
            }
            // JXL codestream: FF 0A
            if (u(0) == 0xFF && u(1) == 0x0A) return true
            // JXL container: 00 00 00 0C 4A 58 4C 20 0D 0A 87 0A
            if (length >= 12 &&
                u(0) == 0x00 && u(1) == 0x00 && u(2) == 0x00 && u(3) == 0x0C &&
                u(4) == 0x4A && u(5) == 0x58 && u(6) == 0x4C && u(7) == 0x20 &&
                u(8) == 0x0D && u(9) == 0x0A && u(10) == 0x87 && u(11) == 0x0A
            ) {
                return true
            }
            return false
        }

        internal fun sha256Hex(input: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(input.toByteArray(Charsets.UTF_8))
            val sb = StringBuilder(digest.size * 2)
            for (b in digest) {
                sb.append(String.format("%02x", b))
            }
            return sb.toString()
        }

        internal fun trimDirectoryLru(dir: File, maxBytes: Long) {
            if (!dir.exists() || !dir.isDirectory) return
            val now = System.currentTimeMillis()
            data class FileStat(val file: File, val mtime: Long, val size: Long)
            val rawFiles = dir.listFiles() ?: return
            val stats = ArrayList<FileStat>(rawFiles.size)
            var total = 0L
            for (file in rawFiles) {
                if (!file.isFile) continue
                val mtime = file.lastModified()
                // Skip active in-progress temp files; only allow stale orphans (>5 min) to be evicted.
                if (file.name.endsWith(".tmp") && (now - mtime) < 5L * 60_000L) {
                    continue
                }
                val size = file.length()
                stats.add(FileStat(file, mtime, size))
                total += size
            }
            if (total <= maxBytes) return
            stats.sortBy { it.mtime }
            for (entry in stats) {
                if (total <= maxBytes) break
                if (entry.file.delete()) {
                    total -= entry.size
                }
            }
        }

        private fun directoryBytes(dir: File): Long {
            if (!dir.exists() || !dir.isDirectory) return 0L
            return dir.listFiles()?.sumOf { if (it.isFile) it.length() else 0L } ?: 0L
        }

        private fun deleteChildren(dir: File) {
            if (!dir.exists() || !dir.isDirectory) return
            dir.listFiles()?.forEach { child ->
                runCatching {
                    if (child.isDirectory) child.deleteRecursively() else child.delete()
                }
            }
        }
    }
}
