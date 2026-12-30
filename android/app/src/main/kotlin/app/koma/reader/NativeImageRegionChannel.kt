package app.koma.reader

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import app.koma.reader.mihon.NativeImageCache
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.coroutineContext

/**
 * Native Android `BitmapRegionDecoder` channel (`koma/image_region`) for
 * slicing ultra-tall webtoon strips (>4096px) directly from disk files into
 * GPU-safe JPEG tiles without loading the entire image into Dart or native RAM.
 */
class NativeImageRegionChannel(
    private val context: Context,
) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val writeCounter = AtomicInteger(0)
    // Cap concurrent native BitmapRegionDecoder allocations to prevent OOM
    // spikes during fast webtoon flings, and deduplicate concurrent slices of
    // the exact same source file + geometry.
    private class InFlightSlice(
        val deferred: CompletableDeferred<List<String>?>,
        val waiters: MutableSet<String> = ConcurrentHashMap.newKeySet(),
        @Volatile var job: Job? = null,
    )

    // Strictly serialize native BitmapRegionDecoder allocations (matching
    // Mihon's `ImageDecoder` Semaphore(1)) so two tall webtoon strips never
    // spike CPU or native heap simultaneously during fast flings.
    private val sliceSemaphore = Semaphore(1)
    private val inFlightSlices = ConcurrentHashMap<String, InFlightSlice>()
    private val requestToDedupeKey = ConcurrentHashMap<String, String>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sliceTallImage" -> {
                val path = call.argument<String>("path")
                val maxHeight = call.argument<Int>("maxHeight") ?: 4096
                val tileHeight = call.argument<Int>("tileHeight") ?: 2048
                val maxWidth = call.argument<Int>("maxWidth") ?: DEFAULT_MAX_WIDTH
                val requestId = call.argument<String>("requestId")
                if (path.isNullOrBlank() || maxHeight <= 0 || tileHeight <= 0) {
                    mainHandler.post { result.success(null) }
                    return
                }
                scope.launch {
                    val tiles = runCatching {
                        sliceTallImageDeduped(
                            sourceFile = File(path),
                            tilesDir = File(context.cacheDir, "koma_tiles"),
                            maxHeight = maxHeight,
                            tileHeight = tileHeight,
                            maxWidth = maxWidth,
                            requestId = requestId,
                        )
                    }.getOrNull()
                    mainHandler.post { result.success(tiles) }
                }
            }
            "cancelSlice" -> {
                val requestId = call.argument<String>("requestId")
                if (!requestId.isNullOrBlank()) {
                    cancelSliceRequest(requestId)
                }
                mainHandler.post { result.success(null) }
            }
            "detectBorders" -> {
                val path = call.argument<String>("path")
                val maxTrim = call.argument<Double>("maxTrimFraction") ?: DEFAULT_MAX_TRIM_FRACTION
                if (path.isNullOrBlank() || maxTrim <= 0.0) {
                    mainHandler.post { result.success(null) }
                    return
                }
                scope.launch {
                    val insets = runCatching {
                        detectBordersFromFile(
                            sourceFile = File(path),
                            maxTrimFraction = maxTrim,
                        )
                    }.getOrNull()
                    mainHandler.post { result.success(insets) }
                }
            }
            else -> mainHandler.post { result.notImplemented() }
        }
    }

    private fun cancelSliceRequest(requestId: String) {
        val dedupeKey = requestToDedupeKey.remove(requestId) ?: return
        val entry = inFlightSlices[dedupeKey] ?: return
        synchronized(entry) {
            entry.waiters.remove(requestId)
            if (entry.waiters.isEmpty()) {
                inFlightSlices.remove(dedupeKey, entry)
                entry.deferred.complete(null)
                entry.job?.cancel()
            }
        }
    }

    private suspend fun sliceTallImageDeduped(
        sourceFile: File,
        tilesDir: File,
        maxHeight: Int,
        tileHeight: Int,
        maxWidth: Int,
        requestId: String?,
    ): List<String>? {
        if (!sourceFile.exists() || sourceFile.length() <= 0L) return null
        val dedupeKey = "${sourceFile.absolutePath}|${sourceFile.length()}|${sourceFile.lastModified()}|$maxHeight|$tileHeight|$maxWidth"
        val entry: InFlightSlice
        val isOwner: Boolean
        while (true) {
            val mine = InFlightSlice(CompletableDeferred())
            val existing = inFlightSlices.putIfAbsent(dedupeKey, mine)
            if (existing == null) {
                if (!requestId.isNullOrBlank()) {
                    synchronized(mine) {
                        mine.waiters.add(requestId)
                    }
                    requestToDedupeKey[requestId] = dedupeKey
                }
                mine.job = coroutineContext[Job]
                entry = mine
                isOwner = true
                break
            } else if (!requestId.isNullOrBlank()) {
                val joined = synchronized(existing) {
                    if (existing.deferred.isCompleted) {
                        false
                    } else {
                        existing.waiters.add(requestId)
                        true
                    }
                }
                if (joined) {
                    requestToDedupeKey[requestId] = dedupeKey
                    entry = existing
                    isOwner = false
                    break
                }
                inFlightSlices.remove(dedupeKey, existing)
            } else {
                entry = existing
                isOwner = false
                break
            }
        }
        if (!isOwner) {
            return try {
                entry.deferred.await()
            } finally {
                if (!requestId.isNullOrBlank()) {
                    requestToDedupeKey.remove(requestId, dedupeKey)
                    synchronized(entry) {
                        entry.waiters.remove(requestId)
                    }
                }
            }
        }
        return try {
            val result = sliceSemaphore.withPermit {
                sliceTallImageFile(
                    sourceFile = sourceFile,
                    tilesDir = tilesDir,
                    maxHeight = maxHeight,
                    tileHeight = tileHeight,
                    maxWidth = maxWidth,
                )
            }
            entry.deferred.complete(result)
            result
        } catch (ce: CancellationException) {
            entry.deferred.complete(null)
            throw ce
        } catch (t: Throwable) {
            entry.deferred.complete(null)
            throw t
        } finally {
            synchronized(entry) {
                for (waiter in entry.waiters) {
                    requestToDedupeKey.remove(waiter, dedupeKey)
                }
                entry.waiters.clear()
            }
            inFlightSlices.remove(dedupeKey, entry)
        }
    }

    private suspend fun sliceTallImageFile(
        sourceFile: File,
        tilesDir: File,
        maxHeight: Int,
        tileHeight: Int,
        maxWidth: Int = DEFAULT_MAX_WIDTH,
    ): List<String>? {
        if (!sourceFile.exists() || sourceFile.length() <= 0L) return null

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(sourceFile.absolutePath, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= maxHeight) {
            return null
        }

        val sampleSize = computeInSampleSize(width, maxWidth)
        val ext = "jpg"

        if (!tilesDir.exists()) tilesDir.mkdirs()
        val fingerprint = NativeImageCache.sha256Hex(
            "${sourceFile.absolutePath}|${sourceFile.length()}|${sourceFile.lastModified()}|$maxHeight|$tileHeight|$sampleSize|$ext",
        ).take(24)

        val tileCount = (height + tileHeight - 1) / tileHeight
        val expectedFiles = List(tileCount) { idx ->
            File(tilesDir, "${fingerprint}_$idx.$ext")
        }
        if (expectedFiles.all { it.exists() && it.length() > 0L }) {
            val now = System.currentTimeMillis()
            expectedFiles.forEach { it.setLastModified(now) }
            return expectedFiles.map { it.absolutePath }
        }

        val decoder = openRegionDecoder(sourceFile.absolutePath) ?: return null
        try {
            val decodeOpts = BitmapFactory.Options().apply {
                inPreferredConfig = Bitmap.Config.ARGB_8888
                inSampleSize = sampleSize
            }
            val compressFormat = Bitmap.CompressFormat.JPEG
            val outPaths = ArrayList<String>(tileCount)
            var y = 0
            var idx = 0
            while (y < height) {
                coroutineContext.ensureActive()
                val sliceH = minOf(tileHeight, height - y)
                val target = expectedFiles[idx]
                val region = Rect(0, y, width, y + sliceH)
                val bitmap = decoder.decodeRegion(region, decodeOpts) ?: return null
                try {
                    val tmp = File(tilesDir, "${target.name}.${System.nanoTime()}.tmp")
                    try {
                        FileOutputStream(tmp).use { out ->
                            if (!bitmap.compress(compressFormat, TILE_COMPRESS_QUALITY, out)) {
                                return null
                            }
                            out.flush()
                        }
                        coroutineContext.ensureActive()
                        // Rely on atomic POSIX rename replacement instead of
                        // deleting target first, which opens a FileNotFound
                        // race window for concurrent ImageProviders.
                        if (!tmp.renameTo(target)) {
                            tmp.copyTo(target, overwrite = true)
                            tmp.delete()
                        }
                        target.setLastModified(System.currentTimeMillis())
                    } finally {
                        runCatching { if (tmp.exists()) tmp.delete() }
                    }
                } finally {
                    bitmap.recycle()
                }
                outPaths.add(target.absolutePath)
                y += sliceH
                idx++
            }
            if (writeCounter.incrementAndGet() % 20 == 0) {
                NativeImageCache.trimDirectoryLru(tilesDir, 100L * 1024 * 1024)
            }
            return outPaths
        } finally {
            runCatching { decoder.recycle() }
        }
    }

    @Suppress("DEPRECATION")
    private fun openRegionDecoder(path: String): BitmapRegionDecoder? {
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                BitmapRegionDecoder.newInstance(path)
            } else {
                BitmapRegionDecoder.newInstance(path, false)
            }
        }.getOrNull()
    }

    private fun detectBordersFromFile(
        sourceFile: File,
        maxTrimFraction: Double,
    ): List<Double>? {
        if (!sourceFile.exists() || sourceFile.length() <= 0L) return null

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(sourceFile.absolutePath, bounds)
        val outW = bounds.outWidth
        val outH = bounds.outHeight
        if (outW < 8 || outH < 8) return null

        val maxDim = maxOf(outW, outH)
        val rawSample = (maxDim / BORDER_SAMPLE_MAX_DIM).coerceAtLeast(1)
        val sampleSize = Integer.highestOneBit(rawSample).coerceAtLeast(1)
        val thumbOpts = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.RGB_565
        }
        val thumb = BitmapFactory.decodeFile(sourceFile.absolutePath, thumbOpts) ?: return null
        return try {
            val w = thumb.width
            val h = thumb.height
            if (w < 8 || h < 8) {
                listOf(0.0, 0.0, 0.0, 0.0)
            } else {
                val pixels = IntArray(w * h)
                thumb.getPixels(pixels, 0, w, 0, 0, w, h)
                analyzeArgbBorders(pixels, w, h, maxTrimFraction)
            }
        } finally {
            thumb.recycle()
        }
    }

    fun dispose() {
        inFlightSlices.clear()
        requestToDedupeKey.clear()
        scope.cancel()
        mainHandler.removeCallbacksAndMessages(null)
    }

    companion object {
        private const val DEFAULT_MAX_WIDTH = 1800
        private const val TILE_COMPRESS_QUALITY = 88
        private const val BORDER_SAMPLE_MAX_DIM = 96
        private const val DEFAULT_MAX_TRIM_FRACTION = 0.18

        internal fun computeInSampleSize(width: Int, maxWidth: Int): Int {
            if (maxWidth <= 0 || width <= maxWidth) return 1
            var sample = 1
            while (width / (sample * 2) >= maxWidth) {
                sample *= 2
            }
            return sample
        }

        /**
         * Pure scanline margin detector matching Dart's `analyzeRgbaBorders`:
         * trims uniform near-white (luma >= 235) or near-black (luma <= 20)
         * borders up to [maxTrimFraction] per side with a 4% deviation tolerance.
         */
        internal fun analyzeArgbBorders(
            pixels: IntArray,
            width: Int,
            height: Int,
            maxTrimFraction: Double = DEFAULT_MAX_TRIM_FRACTION,
        ): List<Double> {
            if (width < 8 || height < 8 || pixels.size < width * height) {
                return listOf(0.0, 0.0, 0.0, 0.0)
            }

            fun lumaAt(x: Int, y: Int): Int {
                val argb = pixels[y * width + x]
                val r = (argb ushr 16) and 0xFF
                val g = (argb ushr 8) and 0xFF
                val b = argb and 0xFF
                return (r * 77 + g * 150 + b * 29) ushr 8
            }

            fun isMarginPixel(luma: Int, bright: Boolean): Boolean =
                if (bright) luma >= 235 else luma <= 20

            val stepX = if (width > 1200) 2 else 1
            val stepY = if (height > 1200) 2 else 1

            fun isRowMargin(y: Int, bright: Boolean): Boolean {
                var nonMargin = 0
                val sampled = (width + stepX - 1) / stepX
                val allowed = (sampled * 0.04).toInt()
                var x = 0
                while (x < width) {
                    if (!isMarginPixel(lumaAt(x, y), bright)) {
                        nonMargin++
                        if (nonMargin > allowed) return false
                    }
                    x += stepX
                }
                return true
            }

            fun isColMargin(x: Int, yStart: Int, yEnd: Int, bright: Boolean): Boolean {
                val span = yEnd - yStart
                if (span <= 0) return false
                var nonMargin = 0
                val sampled = (span + stepY - 1) / stepY
                val allowed = (sampled * 0.04).toInt()
                var y = yStart
                while (y < yEnd) {
                    if (!isMarginPixel(lumaAt(x, y), bright)) {
                        nonMargin++
                        if (nonMargin > allowed) return false
                    }
                    y += stepY
                }
                return true
            }

            val corners = intArrayOf(
                lumaAt(0, 0),
                lumaAt(width - 1, 0),
                lumaAt(0, height - 1),
                lumaAt(width - 1, height - 1),
            )
            val brightCorners = corners.count { it >= 235 }
            val darkCorners = corners.count { it <= 20 }
            if (brightCorners < 2 && darkCorners < 2) {
                return listOf(0.0, 0.0, 0.0, 0.0)
            }
            val bright = brightCorners >= darkCorners

            val maxTop = (height * maxTrimFraction).toInt()
            val maxLeft = (width * maxTrimFraction).toInt()

            var topPx = 0
            while (topPx < maxTop && isRowMargin(topPx, bright)) {
                topPx++
            }
            var bottomPx = 0
            while (bottomPx < maxTop && isRowMargin(height - 1 - bottomPx, bright)) {
                bottomPx++
            }
            val yStart = topPx
            val yEnd = height - bottomPx
            var leftPx = 0
            while (leftPx < maxLeft && isColMargin(leftPx, yStart, yEnd, bright)) {
                leftPx++
            }
            var rightPx = 0
            while (rightPx < maxLeft && isColMargin(width - 1 - rightPx, yStart, yEnd, bright)) {
                rightPx++
            }

            fun clean(px: Int, dim: Int): Double {
                val frac = px.toDouble() / dim.toDouble()
                return if (frac < 0.02) 0.0 else frac.coerceIn(0.0, maxTrimFraction)
            }

            return listOf(
                clean(leftPx, width),
                clean(topPx, height),
                clean(rightPx, width),
                clean(bottomPx, height),
            )
        }
    }
}
