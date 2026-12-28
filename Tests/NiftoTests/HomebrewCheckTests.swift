// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The automatic check, on a fake brew whose catalogue is three days old: a check is due as soon as it is turned on.
@MainActor
@Suite("Homebrew automatic check", .serialized, .timeLimit(.minutes(1)))
final class HomebrewCheckTests {

    private static let enabledKey = "homebrew.automaticCheck"
    private static let infoCall = "info --json=v2 --installed"
    private static let outdatedCall = "outdated --json=v2"
    private static let hour: TimeInterval = 3_600

    private let temporary: TemporaryDefaults
    /// The cache folder of the fake brew.
    let cache = FileManager.default.temporaryDirectory.appending(path: "nifto-check-\(UUID().uuidString)")
    let catalogue: URL
    /// While it exists, the scripts that look at it wait or fail.
    let gate: URL
    let oldDate = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 3 * 86_400).rounded())

    var defaults: UserDefaults { temporary.defaults }
    var record: AutomaticCheckRecord { AutomaticCheckRecord(defaults: defaults) }

    init() throws {
        temporary = try TemporaryDefaults()
        let folder = cache.appending(path: "api/internal")
        catalogue = folder.appending(path: "packages.arm64_tahoe.jws.json")
        gate = cache.appending(path: "gate")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: catalogue)
        try dateCatalogue(oldDate)
    }

    deinit { try? FileManager.default.removeItem(at: cache) }

    func dateCatalogue(_ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: catalogue.path)
    }

    func turnOn() { defaults.set(true, forKey: Self.enabledKey) }

    /// `update`: what `brew update` does, then the other commands.
    func makeBrew(update: String, others: String = "", before: String = "") throws -> FakeBrew {
        try FakeBrew(
            BrewScript.wgetOutdated(
                """
                --cache) echo '\(cache.path)' ;;
                update) \(update) ;;
                \(others)
                """, before: before))
    }

    /// What `brew update` does when it worked.
    func good(_ words: String = "Updated 1 tap (homebrew/core).") -> String {
        "touch '\(catalogue.path)'; echo '\(words)'"
    }

    var waitForGate: String {
        "i=0; while [ -f '\(gate.path)' ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i+1)); done"
    }

    /// The Mac's own power mode and connection must not decide of a test.
    func makeCheckedModule(
        _ brew: URL, isLowPower: Bool = false, launchedAt: Date = .distantPast,
        connections: AsyncStream<AutomaticCheckConditions.Connection> = .never,
        workspace: NotificationCenter = NotificationCenter(), timeAsleep: @escaping () -> Duration = { .zero }
    ) -> HomebrewModule {
        HomebrewModule(
            client: BrewClient(executable: brew), defaults: defaults,
            checkConditions: AutomaticCheckConditions(
                readsLowPower: { isLowPower }, connections: connections, notifications: NotificationCenter(),
                workspaceNotifications: workspace, timeAsleep: timeAsleep),
            launchedAt: launchedAt)
    }

    func makeCheckedModule(_ brew: FakeBrew) -> HomebrewModule { makeCheckedModule(brew.url) }

    /// A module that has read everything, with the check still off.
    func startedModule(_ brew: FakeBrew) async throws -> HomebrewModule {
        let module = makeCheckedModule(brew)
        module.start()
        await module.waitUntilIdle()
        try #require(module.lastUpdate == oldDate)
        return module
    }

    /// Returns once brew has started `update`.
    func waitForUpdate(_ brew: FakeBrew) async throws {
        try #require(try await waitUntil { brew.calls.contains("update") })
    }

    /// The calls made after `update` started.
    func callsAfterUpdate(_ brew: FakeBrew) throws -> [String] {
        let calls = brew.calls
        return Array(calls[(try #require(calls.firstIndex(of: "update")) + 1)...])
    }

    // MARK: Results

    @Test func theCheckRunsAndRecordsSuccess() async throws {
        let brew = try makeBrew(update: good())
        var earlier = record
        earlier.record(BrewCheckFailure(reason: .offline, date: oldDate + 1, lastLines: []))
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(brew.calls.count { $0 == "update" } == 1)
        #expect(record.lastFailure == nil)
        #expect(record.failureCount == 0)
        let date = try #require(module.lastUpdate)
        #expect(date > oldDate)
        #expect(record.lastAttempt == date)
        #expect(module.checkDecision == .wait(until: date + 86_400))
        #expect(try callsAfterUpdate(brew).contains(Self.outdatedCall))
        #expect(module.session.output.isEmpty)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func exitZeroWithoutANewDateIsAFailure() async throws {
        let brew = try makeBrew(update: "echo 'Nothing was done'")
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(record.lastFailure?.reason == .other)
        #expect(record.lastFailure?.lastLines == ["Nothing was done"])
        #expect(record.failureCount == 1)
        #expect(module.lastUpdate == oldDate)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedCheckIsRecordedQuietly() async throws {
        let brew = try makeBrew(update: "echo 'fatal: Could not resolve host: github.com' >&2; exit 1")
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        let failure = try #require(record.lastFailure)
        #expect(failure.reason == .offline)
        #expect(module.checkDecision == .wait(until: failure.date + 120))
        #expect(module.session.errorMessage == nil)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The search on screen runs again only when a new catalogue may find something else.
    @Test(arguments: [("Already up-to-date.", false), ("Updated 1 tap (homebrew/core).", true)])
    func nothingNewMeansNoSearch(_ words: String, _ searchesAgain: Bool) async throws {
        let brew = try makeBrew(update: good(words), others: "search) echo wget ;;")
        let module = try await startedModule(brew)
        module.search("wget")
        await module.waitUntilIdle()

        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        let calls = try callsAfterUpdate(brew)
        #expect(calls.contains { $0.hasPrefix("search") } == searchesAgain)
        #expect(calls.contains(Self.infoCall))
        #expect(calls.contains(Self.outdatedCall))
        #expect(try #require(module.lastUpdate) > oldDate)
        #expect(module.lastUpdate == record.lastAttempt)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    // MARK: Reads that fail meanwhile

    /// Every kind of read, and a check that has nothing else to read again: it found nothing new, or failed.
    @Test(arguments: ["info", "outdated"], [true, false])
    func aReadThatFailedDuringTheCheckIsMadeAgain(_ read: String, _ works: Bool) async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(
            update: "\(waitForGate); " + (works ? good("Already up-to-date.") : "exit 1"),
            before: "if [ \"$1\" = \(read) ] && [ -f '\(gate.path)' ]; then echo 'Error: boom' >&2; exit 1; fi")
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        try #require(try await waitUntil { module.updates.areUnreadable })
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(!module.updates.areUnreadable)
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.installed.map(\.name) == ["wget"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The command that stopped the check reloads nothing itself.
    @Test func aReadThatFailedBeforeTheCheckWasStoppedIsMadeAgain() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(
            update: "exec sleep 30", others: "doctor) exit 0 ;;",
            before: "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then exit 1; fi")
        turnOn()
        let module = makeCheckedModule(brew)
        module.start()
        try await waitForUpdate(brew)
        try #require(try await waitUntil { module.updates.areUnreadable })
        try FileManager.default.removeItem(at: gate)

        module.doctor()
        await module.waitUntilIdle()

        #expect(module.outdated.map(\.name) == ["wget"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// On a bad network brew may delete its catalogue, and then no read works.
    @Test func aReadIsMadeAgainOnlyOnce() async throws {
        let brew = try makeBrew(update: "sleep 0.5; exit 1", before: "if [ \"$1\" = outdated ]; then exit 1; fi")
        let module = try await startedModule(brew)

        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(try callsAfterUpdate(brew).count { $0 == Self.outdatedCall } == 1)
        #expect(module.updates.areUnreadable)
        #expect(module.session.errorMessage != nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }

}

// MARK: - Stopped, postponed, not needed

extension HomebrewCheckTests {

    @Test func turningOffStopsAndRecordsNothing() async throws {
        let brew = try makeBrew(update: "exec sleep 30")
        turnOn()
        let module = makeCheckedModule(brew)
        module.start()
        try await waitForUpdate(brew)
        let start = ContinuousClock.now

        defaults.set(false, forKey: Self.enabledKey)
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(record.lastAttempt == nil)
        #expect(record.lastFailure == nil)
        #expect(module.checkDecision == .off)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffStopsTheCheck() async throws {
        let brew = try makeBrew(update: "exec sleep 30")
        turnOn()
        let module = makeCheckedModule(brew)
        module.start()
        try await waitForUpdate(brew)
        let start = ContinuousClock.now

        module.stop()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(record.lastAttempt == nil)
        #expect(brew.calls.count { $0 == "update" } == 1)
        withExtendedLifetime(brew) {}
    }

    @Test func aBusyBrewPostponesTheCheck() async throws {
        let brew = try makeBrew(update: good(), others: "upgrade) exec sleep 30 ;;")
        let module = try await startedModule(brew)
        module.upgrade([wget])
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
        let start = Date.now

        turnOn()
        try #require(try await waitUntil { module.checkPostponedAt != nil })

        try expectPostponed(module, since: start)
        #expect(!brew.calls.contains("update"))
        module.session.cancel()
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    @Test func aCheckTheUserStoppedComesBackLater() async throws {
        let brew = try makeBrew(update: "exec sleep 30", others: "doctor) exit 0 ;;")
        turnOn()
        let module = makeCheckedModule(brew)
        module.start()
        try await waitForUpdate(brew)
        let start = Date.now

        module.doctor()
        await module.waitUntilIdle()

        #expect(brew.calls.contains("doctor"))
        try expectPostponed(module, since: start)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    private func expectPostponed(_ module: HomebrewModule, since start: Date) throws {
        let postponed = try #require(module.checkPostponedAt)
        #expect(postponed >= start)
        #expect(module.checkDecision == .wait(until: postponed + 600))
        #expect(record.lastAttempt == nil)
        #expect(record.lastFailure == nil)
    }

    /// The list shown is as new as the date beside it.
    @Test func anUpdateMadeElsewhereCounts() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(
            update: good(),
            before: "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then "
                + #"echo '{"formulae": [], "casks": []}'; exit 0; fi"#)
        let module = try await startedModule(brew)
        try #require(module.outdated.isEmpty && !module.updates.areUnreadable)
        let date = oldDate + 3 * 86_400 - Self.hour

        try FileManager.default.removeItem(at: gate)
        try dateCatalogue(date)
        turnOn()

        #expect(try await waitUntil { module.lastUpdate == date })
        await module.waitUntilIdle()
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.checkDecision == .wait(until: date + 86_400))
        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The Mac slept while the date was read: the check is put off, and the list is as new as before.
    @Test func anUnchangedDateReadsNothing() async throws {
        var timeAsleep = Duration.zero
        let brew = try makeBrew(update: good(), before: "if [ \"$1\" = --cache ]; then \(waitForGate); fi")
        let module = makeCheckedModule(brew.url, timeAsleep: { timeAsleep })
        module.start()
        await module.waitUntilIdle()
        try Data().write(to: gate)
        turnOn()
        try #require(try await waitUntil { brew.calls.count { $0 == "--cache" } == 2 })

        timeAsleep = .seconds(600)
        try FileManager.default.removeItem(at: gate)
        try #require(try await waitUntil { module.checkConditions.wokeAt != nil })
        await module.waitUntilIdle()

        #expect(module.lastUpdate == oldDate)
        #expect(brew.calls.count { $0 == Self.outdatedCall } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// Without it, the retry of a failed check would find nothing to do, and start again at once, for ever.
    @Test func anUpdateMadeElsewhereEndsTheRetries() async throws {
        let brew = try makeBrew(update: good())
        let date = oldDate + 3 * 86_400 - Self.hour
        var earlier = record
        earlier.record(BrewCheckFailure(reason: .offline, date: date - 60, lastLines: []))
        let module = try await startedModule(brew)

        try dateCatalogue(date)
        turnOn()

        #expect(try await waitUntil { module.lastUpdate == date })
        await module.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(200))
        #expect(module.checkDecision == .wait(until: date + 86_400))
        // One for the first reload, one for the check, one for its reload.
        #expect(brew.calls.count { $0 == "--cache" } == 3)
        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The user's reload is held until the check has recorded its result: a second reload would then start for sure.
    @Test func aJoinedCheckReloadsOnce() async throws {
        try Data().write(to: gate)
        let proof = cache.appending(path: "proof")
        let reload = cache.appending(path: "reload")
        func hold(_ command: String, _ file: URL) -> String {
            "if [ \"$1\" = \(command) ]; then while [ -f '\(file.path)' ]; do sleep 0.05; done; fi"
        }
        let brew = try makeBrew(
            update: "\(waitForGate); touch '\(proof.path)' '\(reload.path)'; \(good())",
            before: hold("--cache", proof) + "\n" + hold("--version", reload))
        let module = try await startedModule(brew)
        turnOn()
        try await waitForUpdate(brew)

        module.updateHomebrew()
        try #require(try await waitUntil { module.session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)
        try #require(try await waitUntil { ((try? callsAfterUpdate(brew)) ?? []).contains("--version") })
        try FileManager.default.removeItem(at: proof)
        try #require(try await waitUntil { record.lastAttempt != nil })
        // Leaves a second reload the time to start: it would not wait for the first one.
        try await Task.sleep(for: .milliseconds(300))
        try FileManager.default.removeItem(at: reload)
        await module.waitUntilIdle()

        #expect(brew.calls.count { $0 == "update" } == 1)
        #expect(try callsAfterUpdate(brew).count { $0 == "--version" } == 1)
        // One for the proof, one for the reload. With the old date kept until then, a second check would start at once.
        #expect(try callsAfterUpdate(brew).count { $0 == "--cache" } == 2)
        #expect(record.lastFailure == nil)
        #expect(try #require(record.lastAttempt) > oldDate)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    // MARK: The loop in the module

    @Test func theLoopDoesNotKeepTheModuleBusy() async throws {
        let brew = try makeBrew(update: good())
        let date = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - Self.hour).rounded())
        try dateCatalogue(date)
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        await module.waitUntilIdle()
        #expect(module.checkDecision == .wait(until: date + 86_400))

        module.stop()
        // Due again, and said: nobody listens any more.
        try dateCatalogue(oldDate)
        module.lastUpdate = oldDate
        turnOn()
        try await Task.sleep(for: .milliseconds(300))
        #expect(!brew.calls.contains("update"))
        withExtendedLifetime(brew) {}
    }
}
