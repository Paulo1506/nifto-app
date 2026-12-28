// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import Network
import NiftoCore
import OSLog

/// Runs the automatic check when it is due, for as long as the module is on.
///
/// It sleeps until the date decided, never more than 15 minutes, to notice what does not nudge it: a change of the
/// Mac's clock, or of the setting by `defaults write`.
final class AutomaticCheckLoop {
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew.check")
    private static let longestSleep = Duration.seconds(900)

    private let decide: () -> BrewCheckDecision
    private let work: () async -> Void
    private var sleep: Task<Void, Never>?

    /// `work` must change what `decide` answers, or it starts again at once.
    init(decide: @escaping () -> BrewCheckDecision, work: @escaping () async -> Void) {
        self.decide = decide
        self.work = work
    }

    /// Returns once its task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let decision = decide()
            Self.logger.info("Decision: \(String(describing: decision), privacy: .public)")
            let pause: Duration
            switch decision {
            case .runNow:
                await work()
                continue
            case .wait(let date):
                pause = min(Self.longestSleep, .seconds(max(0, date.timeIntervalSinceNow)))
            case .off, .deferred:
                pause = Self.longestSleep
            }
            // The continuous clock counts the time the Mac is asleep.
            let task = Task { _ = try? await Task.sleep(for: pause, clock: .continuous) }
            sleep = task
            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }

    /// Something the decision depends on changed: decides again now, or once the work in progress has ended.
    func nudge() {
        sleep?.cancel()
    }
}

/// What the Mac says that the automatic check depends on.
final class AutomaticCheckConditions {

    nonisolated struct Connection: Sendable {
        var isOffline = false
        /// Low Data Mode.
        var isConstrained = false
    }

    private(set) var wokeAt: Date?
    /// Online until the Mac says otherwise, which it does well before the first check.
    private(set) var connection = Connection()
    var isLowPower: Bool { readsLowPower() }

    private let readsLowPower: () -> Bool
    private let connections: any AsyncSequence<Connection, Never>
    private let notifications: NotificationCenter
    private let workspaceNotifications: NotificationCenter
    /// How long the Mac has been asleep since a fixed moment.
    private let timeAsleep: () -> Duration
    private var knownTimeAsleep = Duration.zero

    init(
        readsLowPower: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        connections: any AsyncSequence<Connection, Never> = NWPathMonitor().map {
            Connection(isOffline: $0.status != .satisfied, isConstrained: $0.isConstrained)
        },
        notifications: NotificationCenter = .default,
        workspaceNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
        timeAsleep: @escaping () -> Duration = makeSleepMeter()
    ) {
        self.readsLowPower = readsLowPower
        self.connections = connections
        self.notifications = notifications
        self.workspaceNotifications = workspaceNotifications
        self.timeAsleep = timeAsleep
    }

    /// Only the continuous clock goes on while the Mac is asleep.
    private static func makeSleepMeter() -> () -> Duration {
        let (continuous, suspending) = (ContinuousClock.now, SuspendingClock.now)
        return { continuous.duration(to: .now) - suspending.duration(to: .now) }
    }

    /// Dates a wake that no notification has told yet: the sleep of the loop may end before it comes.
    func noticeWake() {
        let total = timeAsleep()
        // The two clocks are not read at the very same moment.
        guard total - knownTimeAsleep > .seconds(1) else { return }
        knownTimeAsleep = total
        wokeAt = .now
    }

    /// Calls `onChange` after each change, until the tasks returned are cancelled.
    func watch(_ onChange: @escaping () -> Void) -> [Task<Void, Never>] {
        // A notification is not `Sendable`: only the fact that it came crosses over.
        let wakes = workspaceNotifications.notifications(named: NSWorkspace.didWakeNotification).map { _ in () }
        let powerChanges = notifications.notifications(named: .NSProcessInfoPowerStateDidChange).map { _ in () }
        return [
            Task {
                for await _ in wakes {
                    wokeAt = .now
                    onChange()
                }
            },
            Task {
                for await _ in powerChanges { onChange() }
            },
            Task {
                for await connection in connections {
                    self.connection = connection
                    onChange()
                }
            },
        ]
    }
}

/// What the automatic check remembers between launches, and the user's choice to run it.
struct AutomaticCheckRecord {
    private enum Key {
        static let isEnabled = "homebrew.automaticCheck"
        static let lastAttempt = "homebrew.check.lastAttempt"
        static let lastFailure = "homebrew.check.lastFailure"
        static let lastWasBusy = "homebrew.check.lastWasBusy"
        static let failureCount = "homebrew.check.failureCount"
        static let debugInterval = "homebrew.check.debugInterval"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isEnabled: Bool { defaults.bool(forKey: Key.isEnabled) }
    var lastAttempt: Date? { defaults.object(forKey: Key.lastAttempt) as? Date }
    /// The last attempt found another brew updating Homebrew. Apart from `lastFailure`, which is there to be shown.
    var lastWasBusy: Bool { defaults.bool(forKey: Key.lastWasBusy) }
    /// Failures in a row; brew busy elsewhere is not one.
    var failureCount: Int { defaults.integer(forKey: Key.failureCount) }

    var lastFailure: BrewCheckFailure? {
        defaults.data(forKey: Key.lastFailure).flatMap { try? JSONDecoder().decode(BrewCheckFailure.self, from: $0) }
    }

    /// The time between two checks. A debug build can shorten it, to try the check without waiting a day.
    var interval: TimeInterval {
        #if DEBUG
            let seconds = defaults.double(forKey: Key.debugInterval)
            if seconds > 0 { return seconds }
        #endif
        return BrewCheckSchedule.interval
    }

    /// `date`: the catalogue's, the same as the one the schedule compares it with.
    mutating func recordSuccess(at date: Date) {
        defaults.set(date, forKey: Key.lastAttempt)
        defaults.removeObject(forKey: Key.lastFailure)
        defaults.removeObject(forKey: Key.lastWasBusy)
        resetFailureCount()
    }

    /// The next failure will be the first in a row.
    mutating func resetFailureCount() {
        defaults.removeObject(forKey: Key.failureCount)
    }

    mutating func record(_ failure: BrewCheckFailure) {
        defaults.set(failure.date, forKey: Key.lastAttempt)
        defaults.set(try? JSONEncoder().encode(failure), forKey: Key.lastFailure)
        let isBusy = failure.reason == .busyElsewhere
        defaults.set(isBusy, forKey: Key.lastWasBusy)
        if !isBusy { defaults.set(failureCount + 1, forKey: Key.failureCount) }
    }
}
