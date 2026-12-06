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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicInteger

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

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sliceTallImage" -> {
                val path = call.argument<String>("path")
                val maxHeight = call.argument<Int>("maxHeight") ?: 4096
                val tileHeight = call.argument<Int>("tileHeight") ?: 2048
                if (path.isNullOrBlank() || maxHeight <= 0 || tileHeight <= 0) {
                    result.success(null)
                    return
                }
                scope.launch {
                    val tiles = runCatching {
                        sliceTallImageFile(
                            sourceFile = File(path),
                            tilesDir = File(context.cacheDir, "koma_tiles"),
                            maxHeight = maxHeight,
                            tileHeight = tileHeight,
                        )
                    }.getOrNull()
                    mainHandler.post { result.success(tiles) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun sliceTallImageFile(
        sourceFile: File,
        tilesDir: File,
        maxHeight: Int,
        tileHeight: Int,
    ): List<String>? {
        if (!sourceFile.exists() || sourceFile.length() <= 0L) return null

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(sourceFile.absolutePath, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= maxHeight) {
            return null
        }

        if (!tilesDir.exists()) tilesDir.mkdirs()
        val fingerprint = NativeImageCache.sha256Hex(
            "${sourceFile.absolutePath}|${sourceFile.length()}|${sourceFile.lastModified()}|$maxHeight|$tileHeight",
        ).take(24)

        val tileCount = (height + tileHeight - 1) / tileHeight
        val expectedFiles = List(tileCount) { idx ->
            File(tilesDir, "${fingerprint}_$idx.jpg")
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
            }
            val outPaths = ArrayList<String>(tileCount)
            var y = 0
            var idx = 0
            while (y < height) {
                val sliceH = minOf(tileHeight, height - y)
                val target = expectedFiles[idx]
                val region = Rect(0, y, width, y + sliceH)
                val bitmap = decoder.decodeRegion(region, decodeOpts) ?: return null
                try {
                    val tmp = File(tilesDir, "${target.name}.${System.nanoTime()}.tmp")
                    try {
                        FileOutputStream(tmp).use { out ->
                            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)) {
                                return null
                            }
                            out.flush()
                        }
                        if (target.exists()) target.delete()
                        if (!tmp.renameTo(target)) {
                            tmp.copyTo(target, overwrite = true)
                            tmp.delete()
                        }
                        target.setLastModified(System.currentTimeMillis())
                    } catch (t: Throwable) {
                        runCatching { if (tmp.exists()) tmp.delete() }
                        throw t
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

    fun dispose() {
        scope.cancel()
        mainHandler.removeCallbacksAndMessages(null)
    }
}
