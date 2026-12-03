package eu.kanade.tachiyomi.network.interceptor

import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Runs at most one [block] per key at a time and hands every concurrent caller
 * the SAME result instance.
 *
 * This exists because a Cloudflare solve is expensive (a hidden WebView) and a
 * single extension call often fires several requests at the same host: Home
 * loads Popular and Latest together, and `search` allows three in flight. The
 * previous `synchronized(lock)` serialized those callers, so the second one
 * waited out the first solve and then ran its OWN full solve - 8s + 8s inside a
 * 15s browse guard. Here a follower waits for the running solve and returns its
 * result instead of starting a second one.
 *
 * Nothing is cached: the leader removes its entry in `finally`, so the next
 * call after it finishes runs the block again. A follower whose [waitBudgetMs]
 * expires gets `null` - it must never block past the caller's own deadline.
 *
 * Pure Kotlin on purpose (no `android.*`), so it is unit-testable on the JVM.
 */
class SolveGate<R : Any> {
    private val runs = ConcurrentHashMap<String, CompletableFuture<R>>()

    fun run(key: String, waitBudgetMs: Long, block: () -> R): R? {
        val mine = CompletableFuture<R>()
        val running = runs.putIfAbsent(key, mine)
        if (running == null) {
            try {
                val value = block()
                mine.complete(value)
                return value
            } catch (t: Throwable) {
                // Followers must see the same failure, not a silent null.
                mine.completeExceptionally(t)
                throw t
            } finally {
                runs.remove(key, mine)
            }
        }

        return try {
            running.get(waitBudgetMs.coerceAtLeast(0L), TimeUnit.MILLISECONDS)
        } catch (_: TimeoutException) {
            null
        } catch (e: ExecutionException) {
            // Rethrow the leader's own failure so the interceptor reports the
            // real reason instead of "another solve is running".
            throw e.cause ?: e
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            null
        }
    }
}

/**
 * Remembers a failed verification per host for a short TTL.
 *
 * Without it, the other requests of a browse call each pay the full solve
 * timeout for a challenge that was just proven unpassable. The memo only holds
 * FAILURES: a success is cleared, and an explicit user-initiated solve bypasses
 * the memo entirely so "Solve challenge" is never answered with a stale error.
 */
class FailureMemo<R : Any>(
    private val ttlMs: Long,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    /** Identity-compared on purpose: `remove(key, entry)` must only evict the
     *  exact entry it read, never a newer one recorded in between. */
    private class Entry<R : Any>(val value: R, val recordedAt: Long)

    private val entries = ConcurrentHashMap<String, Entry<R>>()

    fun recent(key: String): R? {
        val entry = entries[key] ?: return null
        if (clock() - entry.recordedAt >= ttlMs) {
            entries.remove(key, entry)
            return null
        }
        return entry.value
    }

    fun record(key: String, value: R) {
        entries[key] = Entry(value, clock())
    }

    fun clear(key: String) {
        entries.remove(key)
    }
}
