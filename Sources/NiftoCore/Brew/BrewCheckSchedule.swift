// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the schedule needs to know to decide on the automatic check.
public struct BrewCheckClock: Sendable {
    public var now: Date
    public var launchedAt: Date
    public var wokeAt: Date?
    /// When Homebrew was last updated, by Nifto or in Terminal.
    public var lastSuccess: Date?
    /// The last check that worked or failed; one that gave way to the user is not kept.
    public var lastAttempt: Date?
    /// Failures in a row.
    public var failureCount: Int
    /// The last attempt found another brew updating Homebrew.
    public var lastWasBusy: Bool
    /// When a check gave way to a command of the user.
    public var postponedAt: Date?
    public var enabled: Bool
    public var lowPower: Bool
    public var constrained: Bool
    public var offline: Bool

    public init(
        now: Date, launchedAt: Date, wokeAt: Date? = nil, lastSuccess: Date? = nil, lastAttempt: Date? = nil,
        failureCount: Int = 0, lastWasBusy: Bool = false, postponedAt: Date? = nil, enabled: Bool = true,
        lowPower: Bool = false, constrained: Bool = false, offline: Bool = false
    ) {
        self.now = now
        self.launchedAt = launchedAt
        self.wokeAt = wokeAt
        self.lastSuccess = lastSuccess
        self.lastAttempt = lastAttempt
        self.failureCount = failureCount
        self.lastWasBusy = lastWasBusy
        self.postponedAt = postponedAt
        self.enabled = enabled
        self.lowPower = lowPower
        self.constrained = constrained
        self.offline = offline
    }

    /// Whether Homebrew was not updated since the last attempt, in Terminal for example. If it was, the failures before
    /// count no more.
    public var isLastAttemptNewest: Bool {
        guard let lastAttempt = past(lastAttempt) else { return false }
        return lastAttempt > past(lastSuccess) ?? .distantPast
    }

    /// A date in the future counts as none: the clock was moved back, and waiting for that date would block the checks.
    func past(_ date: Date?) -> Date? { date.flatMap { $0 <= now ? $0 : nil } }
}

public enum BrewCheckDecision: Sendable, Equatable {
    /// Why no check starts, even when one is due.
    public enum Deferral: Sendable { case lowPower, lowData, offline }

    case off
    case wait(until: Date)
    case deferred(Deferral)
    case runNow
}

/// Decides when the automatic check of Homebrew runs: once a day, sooner after a failure.
public enum BrewCheckSchedule {
    public static let interval: TimeInterval = 86_400
    /// How long to wait after the first failure in a row, the second… The last one is for all those that follow.
    static let backoff: [TimeInterval] = [120, 600, 1_800, 7_200, 86_400]
    static let busyDelay: TimeInterval = 1_800
    static let postponement: TimeInterval = 600
    static let launchDelay: TimeInterval = 120
    static let wakeDelay: TimeInterval = 90

    public static func decide(
        _ clock: BrewCheckClock, every interval: TimeInterval = Self.interval
    ) -> BrewCheckDecision {
        guard clock.enabled else { return .off }
        if clock.lowPower { return .deferred(.lowPower) }
        if clock.constrained { return .deferred(.lowData) }
        if clock.offline { return .deferred(.offline) }

        let notBefore = [
            dueDate(clock, every: interval),
            clock.past(clock.launchedAt)?.addingTimeInterval(launchDelay),
            clock.past(clock.wokeAt)?.addingTimeInterval(wakeDelay),
            clock.past(clock.postponedAt)?.addingTimeInterval(postponement),
        ]
        guard let date = notBefore.compactMap(\.self).max(), date > clock.now else { return .runNow }
        return .wait(until: date)
    }

    /// `nil`: at once.
    private static func dueDate(_ clock: BrewCheckClock, every interval: TimeInterval) -> Date? {
        if clock.isLastAttemptNewest, let lastAttempt = clock.lastAttempt {
            if clock.lastWasBusy { return lastAttempt + busyDelay }
            if clock.failureCount > 0 { return lastAttempt + backoff[min(clock.failureCount, backoff.count) - 1] }
        }
        return clock.past(clock.lastSuccess).map { $0 + interval }
    }
}
