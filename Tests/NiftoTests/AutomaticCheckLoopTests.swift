// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The parts of the automatic check, without brew: the loop, what wakes it, what it remembers.
@MainActor
@Suite("Automatic check, parts", .serialized, .timeLimit(.minutes(1)))
struct AutomaticCheckLoopTests {

    private let temporary: TemporaryDefaults

    init() throws {
        temporary = try TemporaryDefaults()
    }

    /// A loop whose work makes it wait again, and the number of times it ran.
    private final class Probe {
        var decision: BrewCheckDecision
        private(set) var runs = 0
        private(set) var decisions = 0
        private(set) lazy var loop = AutomaticCheckLoop(
            decide: { [unowned self] in  // swiftlint:disable:this unowned_variable_capture
                decisions += 1
                return decision
            },
            work: { [unowned self] in  // swiftlint:disable:this unowned_variable_capture
                runs += 1
                decision = .off
            })

        init(_ decision: BrewCheckDecision) {
            self.decision = decision
        }
    }

    @Test(arguments: [BrewCheckDecision.off, .deferred(.offline), .wait(until: .distantFuture)])
    func aNudgeMakesTheLoopDecideAgain(_ first: BrewCheckDecision) async throws {
        let probe = Probe(first)
        let task = Task { await probe.loop.run() }
        try #require(try await waitUntil { probe.decisions == 1 })
        await Task.yield()

        probe.decision = .runNow
        probe.loop.nudge()

        #expect(try await waitUntil { probe.runs == 1 })
        task.cancel()
        await task.value
    }

    @Test func theLoopSleepsUntilTheDateDecided() async throws {
        let date = Date.now + 0.3
        let probe = Probe(.wait(until: date))
        let task = Task { await probe.loop.run() }
        try #require(try await waitUntil { probe.decisions == 1 })
        probe.decision = .runNow

        #expect(try await waitUntil { probe.runs == 1 })
        #expect(Date.now >= date)
        task.cancel()
        await task.value
    }

    @Test func cancellingEndsTheLoopDuringItsSleep() async throws {
        let probe = Probe(.off)
        let task = Task { await probe.loop.run() }
        try #require(try await waitUntil { probe.decisions == 1 })
        await Task.yield()
        let start = ContinuousClock.now

        task.cancel()
        await task.value

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(probe.decisions == 1)
    }

    // MARK: What wakes it

    private func wait(for conditions: AutomaticCheckConditions, after act: () -> Void) async throws -> Bool {
        var changes = 0
        let tasks = conditions.watch { changes += 1 }
        defer { for task in tasks { task.cancel() } }
        // The tasks start watching before this one goes on.
        try await Task.sleep(for: .milliseconds(50))
        act()
        return try await waitUntil(attempts: 100) { changes == 1 }
    }

    @Test func aWakeIsDatedAndSaid() async throws {
        let workspace = NotificationCenter()
        let conditions = AutomaticCheckConditions(
            connections: AsyncStream.never, notifications: NotificationCenter(), workspaceNotifications: workspace)
        let start = Date.now

        let isSaid = try await wait(for: conditions) {
            workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        }

        #expect(isSaid)
        #expect(try #require(conditions.wokeAt) >= start)
    }

    /// Dated again at each decision, one sleep would put the check off for ever.
    @Test func eachSleepIsNoticedOnce() async throws {
        var timeAsleep = Duration.zero
        let conditions = AutomaticCheckConditions(
            connections: AsyncStream.never, notifications: NotificationCenter(),
            workspaceNotifications: NotificationCenter(), timeAsleep: { timeAsleep })
        timeAsleep = .milliseconds(1)
        conditions.noticeWake()
        #expect(conditions.wokeAt == nil)

        timeAsleep = .seconds(60)
        conditions.noticeWake()
        let first = try #require(conditions.wokeAt)
        try await Task.sleep(for: .milliseconds(5))
        conditions.noticeWake()
        #expect(conditions.wokeAt == first)

        timeAsleep = .seconds(120)
        conditions.noticeWake()
        #expect(try #require(conditions.wokeAt) > first)
    }

    @Test func aPowerModeChangeIsSaid() async throws {
        let notifications = NotificationCenter()
        var isLowPower = false
        let conditions = AutomaticCheckConditions(
            readsLowPower: { isLowPower }, connections: AsyncStream.never, notifications: notifications,
            workspaceNotifications: NotificationCenter())

        let isSaid = try await wait(for: conditions) {
            isLowPower = true
            notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }

        #expect(isSaid)
        #expect(conditions.isLowPower)
    }

    @Test func aConnectionChangeIsKeptAndSaid() async throws {
        let (connections, changes) = AsyncStream.makeStream(of: AutomaticCheckConditions.Connection.self)
        let conditions = AutomaticCheckConditions(
            connections: connections, notifications: NotificationCenter(), workspaceNotifications: NotificationCenter())
        #expect(!conditions.connection.isOffline)

        let isSaid = try await wait(for: conditions) { changes.yield(.init(isOffline: true, isConstrained: true)) }

        #expect(isSaid)
        #expect(conditions.connection.isOffline)
        #expect(conditions.connection.isConstrained)
    }

    // MARK: What it remembers

    private func failure(_ reason: BrewCheckFailure.Reason, _ date: Date) -> BrewCheckFailure {
        BrewCheckFailure(reason: reason, date: date, lastLines: ["Error: no"])
    }

    /// Read back by another record, as after Nifto was quit and opened again.
    @Test func failuresAreCountedUntilASuccess() {
        let date = Date(timeIntervalSince1970: 1_800_000_000.123)
        var record = AutomaticCheckRecord(defaults: temporary.defaults)
        var saved: AutomaticCheckRecord { AutomaticCheckRecord(defaults: temporary.defaults) }

        record.record(failure(.offline, date))
        record.record(failure(.other, date + 1))
        #expect(saved.failureCount == 2)
        #expect(saved.lastFailure == failure(.other, date + 1))
        #expect(saved.lastAttempt == date + 1)

        record.record(failure(.busyElsewhere, date + 2))
        #expect(saved.failureCount == 2)
        #expect(saved.lastFailure?.reason == .busyElsewhere)
        #expect(saved.lastAttempt == date + 2)

        record.recordSuccess(at: date + 3)
        #expect(saved.failureCount == 0)
        #expect(saved.lastFailure == nil)
        #expect(saved.lastAttempt == date + 3)
    }

    /// The last failure kept will not always be the check's own.
    @Test func busyHasItsOwnKey() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var record = AutomaticCheckRecord(defaults: temporary.defaults)
        #expect(!record.lastWasBusy)
        record.record(failure(.busyElsewhere, date))
        temporary.defaults.set(try JSONEncoder().encode(failure(.offline, date)), forKey: "homebrew.check.lastFailure")
        #expect(record.lastWasBusy)

        record.record(failure(.offline, date + 1))
        #expect(!record.lastWasBusy)

        record.record(failure(.busyElsewhere, date + 2))
        record.recordSuccess(at: date + 3)
        #expect(!record.lastWasBusy)
    }

    @Test func aDebugBuildCanShortenTheInterval() {
        let record = AutomaticCheckRecord(defaults: temporary.defaults)
        #expect(record.interval == 86_400)
        temporary.defaults.set(300, forKey: "homebrew.check.debugInterval")
        #expect(record.interval == 300)
    }
}

extension AsyncStream {
    /// Gives nothing and never ends.
    static var never: Self { Self { _ in } }
}
