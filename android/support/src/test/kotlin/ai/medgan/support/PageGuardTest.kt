package ai.medgan.support

import ai.medgan.support.internal.LoadWatchdog
import ai.medgan.support.internal.ReloadBudget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageGuardTest {
    /** A scheduler the test fires by hand. */
    private class ManualClock {
        val pending = mutableMapOf<Int, () -> Unit>()
        val delays = mutableListOf<Long>()
        private var next = 0

        fun schedule(delayMs: Long, work: () -> Unit): () -> Unit {
            val id = next++
            delays += delayMs
            pending[id] = work
            return { pending.remove(id) }
        }

        fun fire() {
            val all = pending.values.toList()
            pending.clear()
            all.forEach { it() }
        }
    }

    @Test
    fun timeoutFiresOnceWhenTheMessageNeverComes() {
        val clock = ManualClock()
        val watchdog = LoadWatchdog(20_000, clock::schedule)
        var timeouts = 0
        watchdog.start { timeouts += 1 }
        assertEquals(listOf(20_000L), clock.delays)
        assertTrue(watchdog.isRunning)
        clock.fire()
        assertEquals(1, timeouts)
        assertFalse(watchdog.isRunning)
        clock.fire()
        assertEquals(1, timeouts)
    }

    @Test
    fun readyCancelsTheTimeoutAndARestartReplacesIt() {
        val clock = ManualClock()
        val watchdog = LoadWatchdog(20_000, clock::schedule)
        var timeouts = 0
        watchdog.start { timeouts += 1 }
        watchdog.cancel()
        clock.fire()
        assertEquals(0, timeouts)
        watchdog.start { timeouts += 10 }
        watchdog.start { timeouts += 1 } // a reload restarts the clock
        assertEquals(1, clock.pending.size)
        clock.fire()
        assertEquals(1, timeouts)
    }

    @Test
    fun defaultTimeoutIsTwentySeconds() {
        assertEquals(20_000L, LoadWatchdog.DEFAULT_TIMEOUT_MS)
    }

    @Test
    fun reloadBudgetStopsAfterTheLimitAndTheUserCanReset() {
        val budget = ReloadBudget()
        assertEquals(3, ReloadBudget.DEFAULT_LIMIT)
        assertTrue(budget.consume())
        assertTrue(budget.consume())
        assertTrue(budget.consume())
        assertFalse("a page that always kills the process stops reloading", budget.consume())
        assertFalse(budget.consume())
        budget.reset()
        assertTrue("Try again starts a fresh budget", budget.consume())
    }
}
