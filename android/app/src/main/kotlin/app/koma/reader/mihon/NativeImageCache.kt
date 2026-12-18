package app.koma.reader.mihon

import eu.kanade.tachiyomi.network.await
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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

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

        val entry = InFlightFetch(CompletableDeferred())
        val winner = if (forceRefresh) {
            inFlight[dedupeKey] = entry
            entry
        } else {
            inFlight.putIfAbsent(dedupeKey, entry) ?: entry
        }
        if (winner !== entry) {
            attachTag(winner, tagKey)
            return try {
                winner.deferred.await()
            } finally {
                detachTag(winner, tagKey)
            }
        }

        attachTag(entry, tagKey)
        return try {
            val result = withContext(Dispatchers.IO) {
                downloadAtomically(
                    target = target,
                    client = client,
                    request = request,
                    pool = pool,
                    entry = entry,
                )
            }
            entry.deferred.complete(result)
            result
        } catch (t: Throwable) {
            entry.deferred.completeExceptionally(t)
            throw t
        } finally {
            detachTag(entry, tagKey)
            inFlight.remove(dedupeKey, entry)
        }
    }

    private fun attachTag(entry: InFlightFetch, tagKey: String) {
        synchronized(tagLock) {
            entry.tagCounts[tagKey] = (entry.tagCounts[tagKey] ?: 0) + 1
            activeFetchesByTag.getOrPut(tagKey) { mutableSetOf() }.add(entry)
        }
    }

    private fun detachTag(entry: InFlightFetch, tagKey: String) {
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
        }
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

        val call = client.newCall(request)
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
        try {
            // Cancellable OkHttp enqueue so withTimeoutOrNull aborts DNS /
            // connect / TTFB immediately instead of blocking Dispatchers.IO.
            call.await().use { response ->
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
            // Atomic replace on POSIX/Android without deleting target first.
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            target.setLastModified(System.currentTimeMillis())

            val normPool = normalizePool(pool)
            val counter = writeCounters.computeIfAbsent(normPool) { AtomicInteger(0) }
            if (counter.incrementAndGet() % evictEveryNWrites == 0) {
                trimPool(normPool)
            }
            return target
        } catch (t: Throwable) {
            runCatching { if (tmp.exists()) tmp.delete() }
            throw t
        } finally {
            entry.callRef.set(null)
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
            val files = dir.listFiles()?.filter { file ->
                if (!file.isFile) return@filter false
                // Skip active in-progress temp files; only allow stale orphans (>5 min) to be evicted.
                if (file.name.endsWith(".tmp") && (now - file.lastModified()) < 5L * 60_000L) {
                    return@filter false
                }
                true
            } ?: return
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
