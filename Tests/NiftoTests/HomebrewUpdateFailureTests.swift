// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Observation
import Synchronization
import Testing

@testable import Nifto

// MARK: - Update Homebrew

extension HomebrewCheckTests {

    nonisolated private static let offlineLine = "fatal: Could not resolve host: github.com"
    nonisolated private static let failsOffline = "echo '\(offlineLine)' >&2; exit 1"
    nonisolated private static let busyLine = "Error: Another `brew update` process is already running."
    nonisolated private static let failsBusy = "echo '\(busyLine)' >&2; exit 1"

    private func shownFailure(_ module: HomebrewModule) -> BrewCheckFailure? {
        if case .failed(let failure, _) = module.line { failure } else { nil }
    }

    /// After the catalogue's date, so that it shows.
    private func keepFailure(_ reason: BrewCheckFailure.Reason = .timedOut) -> BrewCheckFailure {
        let failure = BrewCheckFailure(reason: reason, date: oldDate + 60, lastLines: ["Error: before"])
        var earlier = record
        earlier.keep(failure)
        return failure
    }

    @Test func aFailedUpdateShowsUntilOneWorks() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: "if [ -f '\(gate.path)' ]; then \(Self.failsOffline); fi; \(good())")
        let module = try await startedModule(brew)
        #expect(module.line == .upToDate(oldDate))

        module.updateHomebrew()
        await module.waitUntilIdle()

        let failure = try #require(shownFailure(module))
        #expect(failure.reason == .offline)
        #expect(failure.lastLines == [Self.offlineLine])
        #expect(record.lastFailure == failure)
        #expect(module.session.errorMessage != nil)

        try FileManager.default.removeItem(at: gate)
        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(module.line == .upToDate(try #require(module.lastUpdate)))
        #expect(record.lastFailure == nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func anUpdateWithoutANewDateRepairsNothing() async throws {
        let brew = try makeBrew(update: "echo 'Nothing was done'")
        let earlier = keepFailure()
        let module = try await startedModule(brew)

        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(shownFailure(module) == earlier)
        #expect(record.lastFailure == earlier)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [(failsOffline, BrewCheckFailure.Reason.offline), (failsBusy, .busyElsewhere)])
    func aFailedUpdateLeavesTheScheduleAlone(_ update: String, _ reason: BrewCheckFailure.Reason) async throws {
        let attempt = oldDate + 30
        var earlier = record
        earlier.record(BrewCheckFailure(reason: .other, date: attempt, lastLines: []))
        let brew = try makeBrew(update: update)
        let module = try await startedModule(brew)

        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == reason)
        #expect(record.failureCount == 1)
        #expect(record.lastAttempt == attempt)
        #expect(!record.lastWasBusy)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func clearingTheOutputKeepsTheReason() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: "echo '\(Self.offlineLine)'; \(waitForGate); echo 'Error: no'; exit 1")
        let module = try await startedModule(brew)
        module.updateHomebrew()
        try #require(try await waitUntil { module.session.output.text.contains(Self.offlineLine) })

        module.session.clearOutput()
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == .offline)
        #expect(shownFailure(module)?.lastLines == [Self.offlineLine, "Error: no"])
        #expect(!module.session.output.text.contains(Self.offlineLine))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theReasonIsLookedForInAllTheText() async throws {
        let brew = try makeBrew(
            update:
                "echo '\(Self.offlineLine)'; i=0; while [ $i -lt 30 ]; do i=$((i+1)); echo \"line $i\"; done; exit 1")
        let module = try await startedModule(brew)

        module.updateHomebrew()
        await module.waitUntilIdle()

        let failure = try #require(shownFailure(module))
        #expect(failure.reason == .offline)
        #expect(failure.lastLines == (11...30).map { "line \($0)" })
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func eachUpdateGivesItsOwnReason() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: "if [ -f '\(gate.path)' ]; then \(Self.failsOffline); fi; echo 'boom'; exit 1")
        let module = try await startedModule(brew)
        module.updateHomebrew()
        await module.waitUntilIdle()
        try #require(shownFailure(module)?.reason == .offline)

        try FileManager.default.removeItem(at: gate)
        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == .other)
        #expect(shownFailure(module)?.lastLines == ["boom"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func anotherCommandThatFailsIsNotAFailedUpdate() async throws {
        let brew = try makeBrew(update: good(), others: "upgrade) \(Self.failsOffline) ;;")
        let module = try await startedModule(brew)

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(module.session.errorMessage != nil)
        #expect(module.line == .upToDate(oldDate))
        #expect(record.lastFailure == nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aStoppedUpdateKeepsTheOldFailure() async throws {
        let brew = try makeBrew(update: "exec sleep 30")
        let earlier = keepFailure()
        let module = try await startedModule(brew)
        module.updateHomebrew()
        try await waitForUpdate(brew)

        module.session.cancel()
        await module.waitUntilIdle()

        #expect(shownFailure(module) == earlier)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aRefusedUpdateKeepsTheOldFailure() async throws {
        let brew = try makeBrew(update: good(), others: "doctor) exec sleep 30 ;;")
        let earlier = keepFailure()
        let module = try await startedModule(brew)
        module.doctor()
        try #require(try await waitUntil { brew.calls.contains("doctor") })

        module.updateHomebrew()
        try #require(try await waitUntil { module.session.errorMessage != nil })
        module.session.cancel()
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("update"))
        #expect(shownFailure(module) == earlier)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}

// MARK: - The date and the failure

extension HomebrewCheckTests {

    @Test func nothingIsSaidBeforeTheDateIsRead() async throws {
        try FileManager.default.removeItem(at: catalogue)
        try Data().write(to: gate)
        let brew = try makeBrew(update: good(), before: "if [ \"$1\" = --cache ]; then \(waitForGate); fi")
        let failure = keepFailure()
        let module = makeCheckedModule(brew)
        module.start()
        try #require(try await waitUntil { brew.calls.contains("--cache") })
        #expect(module.line == .notRead)

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.line == .failed(failure, lastSuccess: nil))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aNewerDateHidesTheFailure() async throws {
        let brew = try makeBrew(update: good())
        let failure = keepFailure()
        let module = try await startedModule(brew)
        #expect(module.line == .failed(failure, lastSuccess: oldDate))

        try dateCatalogue(failure.date + 60)
        module.reload()
        await module.waitUntilIdle()

        #expect(module.line == .upToDate(failure.date + 60))
        module.stop()
        withExtendedLifetime(brew) {}
    }
}

// MARK: - Automatic check

extension HomebrewCheckTests {

    /// Exit code 0 and the same date: neither the session nor the date changes when the failure is recorded.
    @Test func theLineFollowsTheRecord() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(
            update: "touch '\(gate.path)'; echo 'Nothing was done'",
            before: "if [ \"$1\" = --cache ] && grep -q '^update' \"$0.calls\"; then \(waitForGate); fi")
        try FileManager.default.removeItem(at: gate)
        let module = try await startedModule(brew)
        turnOn()
        try await waitForUpdate(brew)
        try #require(try await waitUntil { ((try? callsAfterUpdate(brew)) ?? []).contains("--cache") })
        try #require(module.line == .upToDate(oldDate))
        let hasChanged = Mutex(false)
        withObservationTracking {
            _ = module.line
        } onChange: {
            hasChanged.withLock { $0 = true }
        }

        try FileManager.default.removeItem(at: gate)
        try #require(try await waitUntil { record.lastFailure != nil })

        #expect(hasChanged.withLock { $0 })
        #expect(shownFailure(module)?.lastLines == ["Nothing was done"])
        await module.waitUntilIdle()
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [false, true])
    func aCheckThatFindsBrewBusyShowsNothingNew(_ hasFailedBefore: Bool) async throws {
        let brew = try makeBrew(update: Self.failsBusy)
        let earlier = hasFailedBefore ? keepFailure() : nil
        let module = try await startedModule(brew)

        turnOn()
        try #require(try await waitUntil { record.lastWasBusy })
        await module.waitUntilIdle()

        #expect(shownFailure(module) == earlier)
        #expect(record.lastFailure == earlier)
        let attempt = try #require(record.lastAttempt)
        #expect(module.checkDecision == .wait(until: attempt + 1_800))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    private func failureReads() -> String {
        func text(_ failure: BrewCheckFailure?) -> String {
            failure.map { "\($0.reason) of \($0.date.timeIntervalSince1970)" } ?? "none"
        }
        let new = UserDefaults(suiteName: settingsPath).flatMap { AutomaticCheckRecord(defaults: $0).lastFailure }
        return "same object: \(text(record.lastFailure)); new object: \(text(new)); file: \(failureInFile(text))"
    }

    private func failureInFile(_ text: (BrewCheckFailure) -> String) -> String {
        guard let file = try? Data(contentsOf: URL(filePath: settingsPath + ".plist")),
            let settings = try? PropertyListSerialization.propertyList(from: file, format: nil) as? [String: Any]
        else { return "not read" }
        guard let value = settings["homebrew.check.lastFailure"] else { return "none" }
        let failure = (value as? Data).flatMap { try? JSONDecoder().decode(BrewCheckFailure.self, from: $0) }
        return failure.map(text) ?? "not decoded"
    }

    /// The first read decides: the next ones only say whether the settings still hold the failure.
    private func expectNoFailure() async throws {
        guard let failure = record.lastFailure else { return }
        let atOnce = failureReads()
        try await Task.sleep(for: .seconds(1))
        Issue.record("\(failure) is still recorded. At once: \(atOnce). After 1 s: \(failureReads())")
    }

    /// The reload after the failed update has read the old list, and waits for the packages.
    @Test func aCheckThatSucceedsDuringTheReloadOfAFailedUpdateWins() async throws {
        let hasFailed = cache.appending(path: "failed")
        let updated = cache.appending(path: "updated")
        let brew = try makeBrew(
            update: "if [ ! -f '\(hasFailed.path)' ]; then touch '\(hasFailed.path)' '\(gate.path)'; "
                + "\(Self.failsOffline); fi; touch '\(updated.path)'; \(good())",
            before: """
                if [ "$1" = info ]; then \(waitForGate); fi
                if [ "$1" = outdated ] && [ ! -f '\(updated.path)' ]; then
                echo '{"formulae": [], "casks": []}'; exit 0; fi
                """)
        let module = try await startedModule(brew)
        module.updateHomebrew()
        try #require(try await waitUntil { brew.calls.count { $0 == "outdated --json=v2" } == 2 })

        turnOn()
        try #require(try await waitUntil { record.lastAttempt != nil })
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.line == .upToDate(try #require(module.lastUpdate)))
        try await expectNoFailure()
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(brew.calls.count { $0 == "update" } == 2)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theLineSaysACheckRunsThenGivesWay() async throws {
        let stopping = cache.appending(path: "stopping")
        let brew = try makeBrew(
            update: "trap 'touch \"\(stopping.path)\"; \(waitForGate); exit 130' INT; touch '\(gate.path)'; "
                + "while :; do sleep 0.05; done",
            others: "doctor) exit 0 ;;")
        let module = try await startedModule(brew)
        turnOn()
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: gate.path) })
        #expect(module.line == .checking)

        module.doctor()
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: stopping.path) })
        #expect(module.line == .stoppingCheck)

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        #expect(module.line == .upToDate(oldDate))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    // MARK: Joined by Update Homebrew

    private func joinedModule(_ brew: FakeBrew, after words: String) async throws -> HomebrewModule {
        let module = try await startedModule(brew)
        turnOn()
        try await waitForUpdate(brew)
        // The words reach the background log before the click.
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: cache.appending(path: "said").path) })
        try await Task.sleep(for: .milliseconds(300))
        module.updateHomebrew()
        try #require(try await waitUntil { module.session.output.text.contains(words) })
        #expect(module.line == .command("brew update"))
        return module
    }

    private func joinable(saying words: String, then end: String) -> String {
        "echo '\(words)'; touch '\(cache.path)/said'; \(waitForGate); \(end)"
    }

    @Test func aJoinedCheckThatFailsKeepsTheTextBeforeTheClick() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: joinable(saying: Self.offlineLine, then: "echo 'Error: no'; exit 1"))
        let module = try await joinedModule(brew, after: Self.offlineLine)

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == .offline)
        #expect(shownFailure(module)?.lastLines == [Self.offlineLine, "Error: no"])
        #expect(record.failureCount == 1)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedCheckThatFindsBrewBusyIsShown() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: joinable(saying: Self.busyLine, then: "exit 1"))
        let module = try await joinedModule(brew, after: Self.busyLine)

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == .busyElsewhere)
        #expect(record.failureCount == 0)
        #expect(record.lastWasBusy)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedCheckWithoutANewDateIsAFailure() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: joinable(saying: "Nothing was done", then: "exit 0"))
        let module = try await joinedModule(brew, after: "Nothing was done")

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(shownFailure(module)?.reason == .other)
        #expect(shownFailure(module)?.lastLines == ["Nothing was done"])
        #expect(record.failureCount == 1)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
