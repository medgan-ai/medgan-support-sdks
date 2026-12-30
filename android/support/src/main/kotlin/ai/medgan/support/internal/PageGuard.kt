package ai.medgan.support.internal

// Limits for one chat screen: how long the page may stay silent, and how many times the screen
// reloads it by itself after the render process dies.

/**
 * Starts a timer when the page starts loading; if the page has not said `ready` or `unavailable`
 * by then, the screen shows its retry message instead of a spinner forever. [schedule] runs the
 * work after the delay on the main thread and returns a function that cancels it.
 */
internal class LoadWatchdog(
    private val timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    private val schedule: (delayMs: Long, work: () -> Unit) -> () -> Unit,
) {
    companion object {
        /** How long the page may take to become ready. */
        const val DEFAULT_TIMEOUT_MS = 20_000L
    }

    private var cancelScheduled: (() -> Unit)? = null

    val isRunning: Boolean get() = cancelScheduled != null

    /** Starts (or restarts) the timer; [onTimeout] runs once if it is not cancelled first. */
    fun start(onTimeout: () -> Unit) {
        cancel()
        cancelScheduled = schedule(timeoutMs) {
            cancelScheduled = null
            onTimeout()
        }
    }

    fun cancel() {
        cancelScheduled?.invoke()
        cancelScheduled = null
    }
}

/**
 * How many times the screen reloads the page by itself after its render process was killed. A page
 * that kills the process every time would otherwise reload forever.
 */
internal class ReloadBudget(private val limit: Int = DEFAULT_LIMIT) {
    companion object {
        const val DEFAULT_LIMIT = 3
    }

    private var used = 0

    /** Takes one automatic reload; false when none is left. */
    fun consume(): Boolean {
        if (used >= limit) return false
        used += 1
        return true
    }

    /** A reload the user asked for starts a fresh budget. */
    fun reset() {
        used = 0
    }
}
