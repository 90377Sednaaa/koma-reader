package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class GroupedNotificationFormatterTest {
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
