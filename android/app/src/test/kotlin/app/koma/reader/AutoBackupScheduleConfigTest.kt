package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AutoBackupScheduleConfigTest {
    @Test
    fun resolveIntervalMillis_clampsAndDisablesProperly() {
        assertNull(AutoBackupScheduleConfig.resolveIntervalMillis(0))
        assertNull(AutoBackupScheduleConfig.resolveIntervalMillis(-1))
        assertEquals(6L * 3600_000L, AutoBackupScheduleConfig.resolveIntervalMillis(1))
        assertEquals(24L * 3600_000L, AutoBackupScheduleConfig.resolveIntervalMillis(24))
        assertEquals(30L * 24L * 3600_000L, AutoBackupScheduleConfig.resolveIntervalMillis(999))
    }

    @Test
    fun resolveFlexMillis_respectsBounds() {
        assertEquals(15L * 60_000L, AutoBackupScheduleConfig.resolveFlexMillis(60L * 60_000L))
        assertEquals(2L * 3600_000L, AutoBackupScheduleConfig.resolveFlexMillis(24L * 3600_000L))
    }
}
