// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

/// When the automatic check runs, from dates alone.
@Suite("BrewCheckSchedule")
struct BrewCheckScheduleTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let minute: TimeInterval = 60
    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400

    private static func ago(_ seconds: TimeInterval) -> Date { now - seconds }

    /// Nifto has been running for a week and never checked: a check is due, unless the test says otherwise.
    private func decide(_ change: (inout BrewCheckClock) -> Void) -> BrewCheckDecision {
        var clock = BrewCheckClock(now: Self.now, launchedAt: Self.ago(7 * Self.day))
        change(&clock)
        return BrewCheckSchedule.decide(clock)
    }

    @Test func aFirstCheckWaitsForTheLaunchDelay() {
        #expect(decide { $0.launchedAt = Self.ago(3 * Self.minute) } == .runNow)
        #expect(decide { $0.launchedAt = Self.ago(30) } == .wait(until: Self.now + 90))
    }

    @Test func aDayAfterTheLastSuccess() {
        #expect(decide { $0.lastSuccess = Self.ago(23 * Self.hour) } == .wait(until: Self.now + Self.hour))
        #expect(decide { $0.lastSuccess = Self.ago(25 * Self.hour) } == .runNow)
    }

    @Test func anotherIntervalReplacesTheDay() {
        let clock = BrewCheckClock(now: Self.now, launchedAt: Self.ago(Self.day), lastSuccess: Self.ago(60))
        #expect(BrewCheckSchedule.decide(clock, every: 300) == .wait(until: Self.now + 240))
    }

    @Test(arguments: [(1, 2 * minute), (2, 10 * minute), (3, 30 * minute), (4, 2 * hour), (5, day), (6, day)])
    func failuresBackOff(_ count: Int, _ delay: TimeInterval) {
        let decision = decide {
            $0.lastSuccess = Self.ago(3 * Self.day)
            $0.lastAttempt = Self.ago(10)
            $0.failureCount = count
        }
        #expect(decision == .wait(until: Self.ago(10) + delay))
    }

    @Test func busyAndPreemptedComeBackSooner() {
        let busy = decide {
            $0.lastSuccess = Self.ago(3 * Self.day)
            $0.lastAttempt = Self.ago(10)
            $0.failureCount = 4
            $0.lastWasBusy = true
        }
        #expect(busy == .wait(until: Self.ago(10) + 30 * Self.minute))

        let preempted = decide {
            $0.lastSuccess = Self.ago(3 * Self.day)
            $0.postponedAt = Self.ago(10)
        }
        #expect(preempted == .wait(until: Self.ago(10) + 10 * Self.minute))
    }

    /// The user updated Homebrew in Terminal after a check that failed, or that found brew busy.
    @Test(arguments: [false, true])
    func aNewerSuccessCancelsTheFailure(_ wasBusy: Bool) {
        let decision = decide {
            $0.lastSuccess = Self.ago(Self.hour)
            $0.lastAttempt = Self.ago(3 * Self.hour)
            $0.failureCount = 1
            $0.lastWasBusy = wasBusy
        }
        #expect(decision == .wait(until: Self.now + 23 * Self.hour))
    }

    /// Without the API, a failed update moves the date too, just before the failure is recorded.
    @Test func aFailureAfterTheLastSuccessIsRetried() {
        let decision = decide {
            $0.lastSuccess = Self.ago(11)
            $0.lastAttempt = Self.ago(10)
            $0.failureCount = 1
        }
        #expect(decision == .wait(until: Self.ago(10) + 2 * Self.minute))
    }

    /// The command that stopped the check may have been "Update Homebrew".
    @Test func aPostponementOnlyDelays() {
        let decision = decide {
            $0.lastSuccess = Self.ago(Self.hour)
            $0.postponedAt = Self.ago(3 * Self.minute)
        }
        #expect(decision == .wait(until: Self.now + 23 * Self.hour))
    }

    @Test func conditionsDeferTheCheck() {
        var clock = BrewCheckClock(now: Self.now, launchedAt: Self.ago(Self.day))
        clock.offline = true
        #expect(BrewCheckSchedule.decide(clock) == .deferred(.offline))
        clock.constrained = true
        #expect(BrewCheckSchedule.decide(clock) == .deferred(.lowData))
        clock.lowPower = true
        #expect(BrewCheckSchedule.decide(clock) == .deferred(.lowPower))
        clock.enabled = false
        #expect(BrewCheckSchedule.decide(clock) == .off)
    }

    @Test func oddClocksAndWakes() {
        #expect(decide { $0.lastSuccess = Self.now + Self.day } == .runNow)
        #expect(decide { $0.wokeAt = Self.ago(30) } == .wait(until: Self.now + 60))
        #expect(decide { $0.wokeAt = Self.ago(2 * Self.minute) } == .runNow)
    }

    /// The clock was moved back: waiting for these dates would block the checks until then.
    @Test func datesInTheFutureAreIgnored() {
        let later = Self.now + 30 * Self.day
        #expect(decide { $0.launchedAt = later } == .runNow)
        #expect(decide { $0.wokeAt = later } == .runNow)
        #expect(decide { $0.postponedAt = later } == .runNow)
        #expect(decide { ($0.lastAttempt, $0.failureCount) = (later, 1) } == .runNow)
        let afterAFailure = decide {
            $0.lastSuccess = later
            ($0.lastAttempt, $0.failureCount) = (Self.ago(10), 1)
        }
        #expect(afterAFailure == .wait(until: Self.now + 110))
    }
}
