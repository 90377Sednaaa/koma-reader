package app.koma.reader.mihon

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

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
    private val inFlight = ConcurrentHashMap<String, CompletableDeferred<File>>()
    private val activeCallsByTag = ConcurrentHashMap<String, MutableSet<Call>>()
    private val writeCounter = AtomicInteger(0)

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
        val target = cacheFileFor(sourceId, pool, url)
        if (!forceRefresh && target.exists() && target.length() > 0L) {
            target.setLastModified(System.currentTimeMillis())
            return target
        }

        val dedupeKey = "${sourceId ?: 0L}|$pool|$url"
        if (!forceRefresh) {
            inFlight[dedupeKey]?.let { existing ->
                return existing.await()
            }
        }

        val deferred = CompletableDeferred<File>()
        val winner = if (forceRefresh) {
            inFlight[dedupeKey] = deferred
            deferred
        } else {
            inFlight.putIfAbsent(dedupeKey, deferred) ?: deferred
        }
        if (winner !== deferred) {
            return winner.await()
        }

        return try {
            val result = withContext(Dispatchers.IO) {
                downloadAtomically(
                    target = target,
                    client = client,
                    request = request,
                    pool = pool,
                    tag = tag,
                )
            }
            deferred.complete(result)
            result
        } catch (t: Throwable) {
            deferred.completeExceptionally(t)
            throw t
        } finally {
            inFlight.remove(dedupeKey, deferred)
        }
    }

    private fun downloadAtomically(
        target: File,
        client: OkHttpClient,
        request: Request,
        pool: String,
        tag: String?,
    ): File {
        val parent = target.parentFile
        if (parent != null && !parent.exists()) parent.mkdirs()

        val call = client.newCall(request)
        val tagKey = tag ?: DEFAULT_TAG
        val bucket = activeCallsByTag.computeIfAbsent(tagKey) {
            Collections.newSetFromMap(ConcurrentHashMap<Call, Boolean>())
        }
        bucket.add(call)

        val tmp = File(
            parent,
            "${target.name}.${System.nanoTime()}.tmp",
        )
        try {
            call.execute().use { response ->
                if (!response.isSuccessful) {
                    throw IOException("HTTP ${response.code} fetching image")
                }
                val body = response.body
                var written = 0L
                body.byteStream().use { input ->
                    FileOutputStream(tmp).use { output ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read <= 0) break
                            output.write(buffer, 0, read)
                            written += read
                        }
                        output.flush()
                    }
                }
                if (written <= 0L) {
                    throw IOException("Empty image response")
                }
            }
            if (target.exists()) target.delete()
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            target.setLastModified(System.currentTimeMillis())

            if (writeCounter.incrementAndGet() % evictEveryNWrites == 0) {
                trimPool(pool)
            }
            return target
        } catch (t: Throwable) {
            runCatching { if (tmp.exists()) tmp.delete() }
            throw t
        } finally {
            bucket.remove(call)
            if (bucket.isEmpty()) {
                activeCallsByTag.remove(tagKey, bucket)
            }
        }
    }

    /** Cancels active OkHttp image downloads matching [tag], or all when null. */
    fun cancelFetches(tag: String? = null) {
        if (tag == null) {
            for (set in activeCallsByTag.values) {
                for (call in set) {
                    runCatching { call.cancel() }
                }
            }
            activeCallsByTag.clear()
            return
        }
        val bucket = activeCallsByTag.remove(tag) ?: return
        for (call in bucket) {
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

    fun totalCacheBytes(): Long =
        directoryBytes(File(cacheRoot, "koma_native_cover_cache")) +
            directoryBytes(File(cacheRoot, "koma_native_reader_cache")) +
            directoryBytes(File(cacheRoot, "koma_tiles"))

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
            val files = dir.listFiles()?.filter { it.isFile } ?: return
            var total = files.sumOf { it.length() }
            if (total <= maxBytes) return
            val sorted = files.sortedBy { it.lastModified() }
            for (file in sorted) {
                if (total <= maxBytes) break
                val size = file.length()
                if (file.delete()) {
                    total -= size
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
