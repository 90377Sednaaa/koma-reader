package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LibraryUpdateNotificationFormatterTest {
    @Test
    fun chopsLongTitlesWithEllipsis() {
        assertEquals("Short Title", LibraryUpdateNotificationFormatter.chopTitle("  Short   Title "))
        val longTitle = "A Very Long Manga Title That Easily Exceeds Forty Five Characters In Length"
        val chopped = LibraryUpdateNotificationFormatter.chopTitle(longTitle, maxLen = 20)
        assertTrue(chopped.length <= 20)
        assertTrue(chopped.endsWith("\u2026"))
    }

    @Test
    fun formatsSingleAndMultiTitleNotificationsWithPrivacyOption() {
        assertEquals(
            "Chainsaw Man \u2022 2 new chapters",
            LibraryUpdateNotificationFormatter.formatContentText(
                titles = listOf("Chainsaw Man"),
                totalNewChapters = 2,
                hideContent = false,
            ),
        )
        assertEquals(
            "2 new chapters across 1 title",
            LibraryUpdateNotificationFormatter.formatContentText(
                titles = listOf("Chainsaw Man"),
                totalNewChapters = 2,
                hideContent = true,
            ),
        )
        assertEquals(
            "5 new chapters across 2 titles",
            LibraryUpdateNotificationFormatter.formatContentText(
                titles = listOf("One Piece", "Kagurabachi"),
                totalNewChapters = 5,
                hideContent = false,
            ),
        )
    }

    @Test
    fun expandedLinesHideTitlesWhenPrivateAndCapAtTenRows() {
        assertNull(
            LibraryUpdateNotificationFormatter.formatExpandedLines(
                titles = listOf("Only One"),
                hideContent = false,
            ),
        )
        assertNull(
            LibraryUpdateNotificationFormatter.formatExpandedLines(
                titles = listOf("Alpha", "Beta"),
                hideContent = true,
            ),
        )
        val twelve = (1..12).map { "Series $it" }
        val expanded = LibraryUpdateNotificationFormatter.formatExpandedLines(
            titles = twelve,
            hideContent = false,
        )!!
        assertTrue(expanded.contains("Series 1"))
        assertTrue(expanded.contains("Series 10"))
        assertFalse(expanded.contains("Series 11"))
        assertTrue(expanded.endsWith("+2 more"))
    }

    @Test
    fun formatsExtensionUpdateContentAndExpandedLines() {
        assertEquals(
            "Extension updates are ready to install",
            LibraryUpdateNotificationFormatter.formatExtensionContentText(emptyList()),
        )
        assertEquals(
            "Comix has an update",
            LibraryUpdateNotificationFormatter.formatExtensionContentText(listOf("Comix")),
        )
        assertEquals(
            "3 extensions can be updated",
            LibraryUpdateNotificationFormatter.formatExtensionContentText(
                listOf("Comix", "MangaDex", "Kagurabachi"),
            ),
        )
        assertNull(
            LibraryUpdateNotificationFormatter.formatExtensionExpandedLines(listOf("Comix")),
        )
        val twelve = (1..12).map { "Ext $it" }
        val expanded = LibraryUpdateNotificationFormatter.formatExtensionExpandedLines(twelve)!!
        assertTrue(expanded.contains("Ext 1"))
        assertTrue(expanded.contains("Ext 10"))
        assertFalse(expanded.contains("Ext 11"))
        assertTrue(expanded.endsWith("+2 more"))
    }

    @Test
    fun childNotificationIdIsDeterministicAndPositive() {
        val idA1 = LibraryUpdateNotificationFormatter.childNotificationId("md:123")
        val idA2 = LibraryUpdateNotificationFormatter.childNotificationId("md:123")
        val idB = LibraryUpdateNotificationFormatter.childNotificationId("md:456")
        assertEquals(idA1, idA2)
        assertNotEquals(idA1, idB)
        assertTrue(idA1 >= 10000)
    }

    @Test
    fun progressAndErrorFormatting() {
        assertEquals("3 / 10 • Solo", LibraryUpdateNotificationFormatter.formatProgressText(3, 10, "Solo"))
        assertEquals("1 title failed to update", LibraryUpdateNotificationFormatter.formatErrorSummary(1))
        assertEquals("4 titles failed to update", LibraryUpdateNotificationFormatter.formatErrorSummary(4))
    }
}
