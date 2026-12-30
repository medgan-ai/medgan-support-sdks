@testable import MedGANSupport
import XCTest

@MainActor
final class PageGuardTests: XCTestCase {
    /// A scheduler the test fires by hand.
    @MainActor
    private final class ManualClock {
        var pending: [Int: @MainActor () -> Void] = [:]
        var delays: [TimeInterval] = []
        private var next = 0

        func schedule(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
            let id = next
            next += 1
            delays.append(delay)
            pending[id] = work
            return { [weak self] in self?.pending[id] = nil }
        }

        func fire() {
            let all = pending
            pending = [:]
            for work in all.values { work() }
        }
    }

    func testTimeoutFiresOnceWhenTheMessageNeverComes() {
        let clock = ManualClock()
        let watchdog = LoadWatchdog(timeout: 20, schedule: clock.schedule)
        var timeouts = 0
        watchdog.start { timeouts += 1 }
        XCTAssertEqual(clock.delays, [20])
        XCTAssertTrue(watchdog.isRunning)
        clock.fire()
        XCTAssertEqual(timeouts, 1)
        XCTAssertFalse(watchdog.isRunning)
        clock.fire()
        XCTAssertEqual(timeouts, 1)
    }

    func testReadyCancelsTheTimeoutAndARestartReplacesIt() {
        let clock = ManualClock()
        let watchdog = LoadWatchdog(timeout: 20, schedule: clock.schedule)
        var timeouts = 0
        watchdog.start { timeouts += 1 }
        watchdog.cancel()
        clock.fire()
        XCTAssertEqual(timeouts, 0)
        watchdog.start { timeouts += 10 }
        watchdog.start { timeouts += 1 } // a reload restarts the clock
        XCTAssertEqual(clock.pending.count, 1)
        clock.fire()
        XCTAssertEqual(timeouts, 1)
    }

    func testDefaultTimeoutIsTwentySeconds() {
        XCTAssertEqual(LoadWatchdog.defaultTimeout, 20)
    }

    func testReloadBudgetStopsAfterTheLimitAndTheUserCanReset() {
        var budget = ReloadBudget()
        XCTAssertEqual(ReloadBudget.defaultLimit, 3)
        XCTAssertTrue(budget.consume())
        XCTAssertTrue(budget.consume())
        XCTAssertTrue(budget.consume())
        XCTAssertFalse(budget.consume(), "a page that always kills the process stops reloading")
        XCTAssertFalse(budget.consume())
        budget.reset()
        XCTAssertTrue(budget.consume(), "Try again starts a fresh budget")
    }
}
