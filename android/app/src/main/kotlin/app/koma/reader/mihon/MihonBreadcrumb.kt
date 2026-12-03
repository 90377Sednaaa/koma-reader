package app.koma.reader.mihon

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Process-death breadcrumb for the native extension host.
 *
 * A hard kill (low-memory killer, ART abort, native crash) leaves neither a
 * Dart exception nor a Java one behind, so the app just disappears with nothing
 * in `CrashLogService`. Every native extension operation writes its phase here
 * before and after the call, so the last line names what was running when the
 * process died:
 *
 * ```
 * adb shell run-as app.koma.reader cat files/mihon-debug/last-op.txt
 * ```
 *
 * Lines are staged in an in-memory buffer and flushed by a single background
 * [HandlerThread]. `mark()` therefore never performs, or blocks on, disk I/O on
 * the caller's thread, and never holds the global lock during a write. The file
 * is capped so it can never grow into a storage problem.
 */
object MihonBreadcrumb {
    private const val tag = "MihonBreadcrumb"
    private const val fileName = "last-op.txt"
    private const val maxBytes = 64L * 1024
    private const val flushThreshold = 4 * 1024

    private val lock = Any()
    @Volatile
    private var directory: File? = null
    private val dateFormat = object : ThreadLocal<SimpleDateFormat>() {
        override fun initialValue(): SimpleDateFormat =
            SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.US)
    }

    /** Lines staged in memory; touched only under [lock]. */
    private val pending = StringBuilder()

    /** A single background thread owns all disk I/O. */
    private val flushThread = HandlerThread("MihonBreadcrumb").apply { start() }
    private val flushHandler: Handler by lazy { Handler(flushThread.looper) }
    private val flushScheduled = AtomicBoolean(false)

    fun init(context: Context) {
        if (directory != null) return
        synchronized(lock) {
            if (directory == null) {
                directory = File(context.applicationContext.filesDir, "mihon-debug").apply {
                    if (!exists()) mkdirs()
                }
            }
        }
    }

    fun mark(operation: String) {
        try {
            val folder = directory ?: return
            val stamp = dateFormat.get()!!.format(Date())
            val line = "$stamp ${Thread.currentThread().name} $operation\n"
            synchronized(lock) {
                pending.append(line)
                // Bound the in-memory buffer if the flusher ever falls behind.
                if (pending.length > maxBytes.toInt()) {
                    pending.delete(0, pending.length - flushThreshold)
                }
            }
            requestFlush(folder)
        } catch (e: Throwable) {
            Log.w(tag, "Could not queue breadcrumb: ${e.message}")
        }
    }

    /** Coalesces bursts into a single background write. Never throws to callers. */
    private fun requestFlush(folder: File) {
        if (!flushScheduled.compareAndSet(false, true)) return
        try {
            flushHandler.post {
                try {
                    drainToDisk(folder)
                } finally {
                    flushScheduled.set(false)
                    // Lines that arrived during the write still need a flush.
                    if (synchronized(lock) { pending.isNotEmpty() }) {
                        requestFlush(folder)
                    }
                }
            }
        } catch (e: Throwable) {
            flushScheduled.set(false)
            Log.w(tag, "Could not schedule breadcrumb flush: ${e.message}")
        }
    }

    /** Runs only on the background flusher thread. */
    private fun drainToDisk(folder: File) {
        val chunk = synchronized(lock) {
            val s = pending.toString()
            pending.setLength(0)
            s
        }
        if (chunk.isEmpty()) return
        try {
            val file = File(folder, fileName)
            if (file.length() > maxBytes) file.delete()
            // ONE buffered write to disk, off the caller's thread.
            file.appendText(chunk)
        } catch (e: Throwable) {
            Log.w(tag, "Could not flush breadcrumb: ${e.message}")
        }
    }

    /** Milliseconds since the operation started, for the closing line. */
    fun elapsedSince(startedAt: Long): Long =
        android.os.SystemClock.elapsedRealtime() - startedAt
}
