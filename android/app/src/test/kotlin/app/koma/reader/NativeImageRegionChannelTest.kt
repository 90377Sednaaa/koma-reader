package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Test

class NativeImageRegionChannelTest {
    @Test
    fun computeInSampleSizeDownscalesWideStripsByPowerOfTwo() {
        assertEquals(1, NativeImageRegionChannel.computeInSampleSize(1080, 1800))
        assertEquals(1, NativeImageRegionChannel.computeInSampleSize(1800, 1800))
        assertEquals(1, NativeImageRegionChannel.computeInSampleSize(3000, 1800))
        assertEquals(2, NativeImageRegionChannel.computeInSampleSize(3600, 1800))
        assertEquals(2, NativeImageRegionChannel.computeInSampleSize(5000, 1800))
        assertEquals(4, NativeImageRegionChannel.computeInSampleSize(7200, 1800))
    }

    @Test
    fun analyzeArgbBordersTrimsUniformWhiteMargins() {
        val w = 100
        val h = 100
        val white = 0xFFFFFFFF.toInt()
        val darkInk = 0xFF202020.toInt()
        val pixels = IntArray(w * h) { white }
        // Fill interior [10..90) x [12..88) with dark ink.
        for (y in 12 until 88) {
            for (x in 10 until 90) {
                pixels[y * w + x] = darkInk
            }
        }
        val insets = NativeImageRegionChannel.analyzeArgbBorders(pixels, w, h)
        assertEquals(0.10, insets[0], 0.001)
        assertEquals(0.12, insets[1], 0.001)
        assertEquals(0.10, insets[2], 0.001)
        assertEquals(0.12, insets[3], 0.001)
    }

    @Test
    fun analyzeArgbBordersReturnsZeroWhenNoUniformBorder() {
        val w = 40
        val h = 40
        val midGray = 0xFF808080.toInt()
        val pixels = IntArray(w * h) { midGray }
        val insets = NativeImageRegionChannel.analyzeArgbBorders(pixels, w, h)
        assertEquals(listOf(0.0, 0.0, 0.0, 0.0), insets)
    }
}
