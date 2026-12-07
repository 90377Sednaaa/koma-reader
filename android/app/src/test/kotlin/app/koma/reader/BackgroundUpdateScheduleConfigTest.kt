package app.koma.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BackgroundUpdateScheduleConfigTest {
    @Test
    fun resolvesPeriodicIntervalsAndCancelsNonPeriodicOnes() {
        assertNull(BackgroundUpdateScheduleConfig.resolveIntervalMillis(null))
        assertNull(BackgroundUpdateScheduleConfig.resolveIntervalMillis("never"))
        assertNull(BackgroundUpdateScheduleConfig.resolveIntervalMillis("onLaunch"))
        assertNull(BackgroundUpdateScheduleConfig.resolveIntervalMillis("unknown"))

        assertEquals(
            6L * 3_600_000L,
            BackgroundUpdateScheduleConfig.resolveIntervalMillis("every6Hours"),
        )
        assertEquals(
            12L * 3_600_000L,
            BackgroundUpdateScheduleConfig.resolveIntervalMillis("every12Hours"),
        )
        assertEquals(
            24L * 3_600_000L,
            BackgroundUpdateScheduleConfig.resolveIntervalMillis("daily"),
        )
        assertEquals(
            48L * 3_600_000L,
            BackgroundUpdateScheduleConfig.resolveIntervalMillis("every2Days"),
        )
    }

    @Test
    fun clampsFlexWindowBetweenFifteenMinutesAndTwoHours() {
        // 6h / 6 = 1h (within bounds)
        assertEquals(
            60L * 60L * 1000L,
            BackgroundUpdateScheduleConfig.resolveFlexMillis(6L * 3_600_000L),
        )
        // 12h / 6 = 2h (at max clamp)
        assertEquals(
            BackgroundUpdateScheduleConfig.MAX_FLEX_MS,
            BackgroundUpdateScheduleConfig.resolveFlexMillis(12L * 3_600_000L),
        )
        // 48h / 6 = 8h -> clamped to 2h
        assertEquals(
            BackgroundUpdateScheduleConfig.MAX_FLEX_MS,
            BackgroundUpdateScheduleConfig.resolveFlexMillis(48L * 3_600_000L),
        )
        // Very short interval -> clamped to 15m floor
        assertEquals(
            BackgroundUpdateScheduleConfig.MIN_FLEX_MS,
            BackgroundUpdateScheduleConfig.resolveFlexMillis(30L * 60L * 1000L),
        )
    }
}
