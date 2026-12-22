package app.koma.reader.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetPayloadCodecTest {
    @Test
    fun encodeAndDecodeRoundTrip() {
        val input = listOf(
            WidgetEntry("md:1", "Solo Leveling", "Ch. 120"),
            WidgetEntry("md:2", "Frieren", "Ch. 131"),
        )
        val encoded = WidgetPayloadCodec.encode(input)
        assertEquals(input, WidgetPayloadCodec.decode(encoded))
        assertTrue(WidgetPayloadCodec.decode(null).isEmpty())
    }

    @Test
    fun tileDeepLinkUriIsUniquePerBookmark() {
        val a = WidgetPayloadCodec.buildTileDeepLinkUri("updates", "ext:series/1")
        val b = WidgetPayloadCodec.buildTileDeepLinkUri("updates", "ext:series/2")
        assertNotEquals(a, b)
        assertTrue(a.startsWith("koma://widget/updates/"))
    }

    @Test
    fun shouldMaskForAppLockMatchesState() {
        assertTrue(WidgetPayloadCodec.shouldMaskForAppLock(true))
        assertFalse(WidgetPayloadCodec.shouldMaskForAppLock(false))
    }
}
