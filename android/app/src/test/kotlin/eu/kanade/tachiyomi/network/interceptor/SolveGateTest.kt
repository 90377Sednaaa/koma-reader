package eu.kanade.tachiyomi.network.interceptor

import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger

/**
 * The single-flight contract that keeps a burst of challenged requests to one
 * host from running a WebView each: the first caller verifies, the others ride
 * on its result instead of starting a second solve.
 */
class SolveGateTest {
    @Test
    fun concurrentCallersShareOneRun() {
        val gate = SolveGate<String>()
        val runs = AtomicInteger()
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)

        val leader = thread {
            gate.run("h", 5_000) {
                runs.incrementAndGet()
                started.countDown()
                release.await()
                "R"
            }
        }
        started.await()

        var follower: String? = null
        val f = thread { follower = gate.run("h", 5_000) { runs.incrementAndGet(); "OTHER" } }

        Thread.sleep(100)
        release.countDown()
        leader.join()
        f.join()

        assertEquals(1, runs.get())
        assertEquals("R", follower)
    }

    @Test
    fun differentKeysRunIndependently() {
        val gate = SolveGate<String>()
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)

        val blocked = thread {
            gate.run("a", 5_000) {
                started.countDown()
                release.await()
                "A"
            }
        }
        started.await()

        // A second key must not queue behind the blocked run.
        assertEquals("B", gate.run("b", 1_000) { "B" })

        release.countDown()
        blocked.join()
    }

    @Test
    fun followerPastBudgetGetsNull() {
        val gate = SolveGate<String>()
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)

        val leader = thread {
            gate.run("h", 5_000) {
                started.countDown()
                release.await()
                "LEADER"
            }
        }
        started.await()

        // Budget expires while the leader is still verifying.
        assertNull(gate.run("h", 100) { "SHOULD_NOT_RUN" })

        release.countDown()
        leader.join()
    }

    @Test
    fun nextCallAfterLeaderFinishesRunsAgain() {
        val gate = SolveGate<String>()
        val runs = AtomicInteger()
        assertEquals("1", gate.run("h", 1_000) { runs.incrementAndGet(); "1" })
        assertEquals("2", gate.run("h", 1_000) { runs.incrementAndGet(); "2" })
        assertEquals(2, runs.get())
    }

    @Test
    fun leaderExceptionReachesFollower() {
        val gate = SolveGate<String>()
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)

        val leader = thread {
            try {
                gate.run("h", 5_000) {
                    started.countDown()
                    release.await()
                    throw IOException("x")
                }
            } catch (_: Throwable) {
                // The leader's own failure is asserted by the follower below.
            }
        }
        started.await()

        var followerError: Throwable? = null
        val f = thread {
            try {
                gate.run("h", 5_000) { "NEVER" }
            } catch (t: Throwable) {
                followerError = t
            }
        }
        Thread.sleep(100)
        release.countDown()
        leader.join()
        f.join()

        assertNotNull("follower should have thrown", followerError)
        assertEquals("x", followerError!!.message)
    }
}
