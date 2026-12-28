package app.koma.reader.mihon

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MihonFilterCachePolicyTest {

    @Test
    fun `empty filter list is never cached`() {
        assertFalse(MihonMethodChannelHandler.shouldCacheSerializedFilters(emptyList()))
    }

    @Test
    fun `madara press reset genre placeholder header is never cached`() {
        val serialized = listOf(
            mapOf("type" to "header", "name" to "NOTE: Ignored if using text search!"),
            mapOf("type" to "select", "name" to "Order by", "values" to listOf("Latest", "Popular"), "state" to 0),
            mapOf("type" to "header", "name" to "Press 'Reset' to attempt to show the genres"),
        )
        assertFalse(MihonMethodChannelHandler.shouldCacheSerializedFilters(serialized))
    }

    @Test
    fun `empty genres group is never cached`() {
        val serialized = listOf(
            mapOf("type" to "select", "name" to "Status", "values" to listOf("All", "Ongoing"), "state" to 0),
            mapOf("type" to "group", "name" to "Genres", "items" to emptyList<Any>()),
        )
        assertFalse(MihonMethodChannelHandler.shouldCacheSerializedFilters(serialized))
    }

    @Test
    fun `genres group with only placeholder items is never cached`() {
        val serialized = listOf(
            mapOf(
                "type" to "group",
                "name" to "Genres",
                "items" to listOf(
                    mapOf("type" to "checkbox", "name" to "Loading...", "state" to false),
                ),
            ),
        )
        assertFalse(MihonMethodChannelHandler.shouldCacheSerializedFilters(serialized))
    }

    @Test
    fun `populated genre group is cached`() {
        val serialized = listOf(
            mapOf("type" to "select", "name" to "Sort", "values" to listOf("Latest", "Popular"), "state" to 0),
            mapOf(
                "type" to "group",
                "name" to "Genres",
                "items" to listOf(
                    mapOf("type" to "tristate", "name" to "Action", "state" to 0),
                    mapOf("type" to "tristate", "name" to "Murim", "state" to 0),
                ),
            ),
        )
        assertTrue(MihonMethodChannelHandler.shouldCacheSerializedFilters(serialized))
    }
}
