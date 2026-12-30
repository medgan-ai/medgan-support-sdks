import Foundation

// Limits for one chat screen: how long the page may stay silent, and how many times the screen
// reloads it by itself after the web process dies.

/// Starts a timer when the page starts loading; if the page has not said `ready` or
/// `unavailable` by then, the screen shows its retry message instead of a spinner forever.
@MainActor
final class LoadWatchdog {
    /// Seconds the page may take to become ready.
    static let defaultTimeout: TimeInterval = 20

    /// Runs `work` on the main actor after `delay` seconds; the returned closure cancels it.
    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void

    private let timeout: TimeInterval
    private let schedule: Schedule
    private var cancelScheduled: (() -> Void)?

    init(timeout: TimeInterval = LoadWatchdog.defaultTimeout, schedule: @escaping Schedule = LoadWatchdog.mainQueue) {
        self.timeout = timeout
        self.schedule = schedule
    }

    /// Starts (or restarts) the timer; `onTimeout` runs once if it is not cancelled first.
    func start(_ onTimeout: @escaping @MainActor () -> Void) {
        cancel()
        cancelScheduled = schedule(timeout) { [weak self] in
            self?.cancelScheduled = nil
            onTimeout()
        }
    }

    func cancel() {
        cancelScheduled?()
        cancelScheduled = nil
    }

    var isRunning: Bool { cancelScheduled != nil }

    static func mainQueue(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
        let item = DispatchWorkItem { Task { @MainActor in work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
}

/// How many times the screen reloads the page by itself after the web process was killed.
/// A page that kills the process every time would otherwise reload forever.
struct ReloadBudget: Equatable {
    static let defaultLimit = 3

    let limit: Int
    private(set) var used = 0

    init(limit: Int = ReloadBudget.defaultLimit) {
        self.limit = limit
    }

    /// Takes one automatic reload; false when none is left.
    mutating func consume() -> Bool {
        guard used < limit else { return false }
        used += 1
        return true
    }

    /// A reload the user asked for starts a fresh budget.
    mutating func reset() {
        used = 0
    }
}
