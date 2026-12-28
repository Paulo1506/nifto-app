// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

// MARK: - What the decision is made from

extension HomebrewCheckTests {

    @Test func theDecisionReadsTheMacAndTheRecord() async throws {
        let brew = try makeBrew(update: good())
        turnOn()
        #expect(makeCheckedModule(brew.url, isLowPower: true).checkDecision == .deferred(.lowPower))
        let start = Date.now
        #expect(makeCheckedModule(brew.url, launchedAt: start).checkDecision == .wait(until: start + 120))

        let module = makeCheckedModule(brew)
        var record = record
        record.record(BrewCheckFailure(reason: .busyElsewhere, date: start, lastLines: []))
        #expect(module.checkDecision == .wait(until: start + 1_800))

        record.recordSuccess(at: oldDate)
        defaults.set(4 * 86_400, forKey: "homebrew.check.debugInterval")
        module.lastUpdate = oldDate
        #expect(module.checkDecision == .wait(until: oldDate + 4 * 86_400))
        withExtendedLifetime(brew) {}
    }

    /// Nothing else than the connection changes: it wakes the loop by itself.
    @Test func aConnectionThatComesBackStartsTheCheck() async throws {
        let (connections, changes) = AsyncStream.makeStream(of: AutomaticCheckConditions.Connection.self)
        changes.yield(.init(isOffline: true))
        let brew = try makeBrew(update: good())
        let module = makeCheckedModule(brew.url, connections: connections)
        module.start()
        await module.waitUntilIdle()
        turnOn()
        #expect(module.checkDecision == .deferred(.offline))
        changes.yield(.init(isConstrained: true))
        #expect(try await waitUntil { module.checkDecision == .deferred(.lowData) })
        #expect(!brew.calls.contains("update"))

        changes.yield(.init())

        try await waitForUpdate(brew)
        await module.waitUntilIdle()
        #expect(record.lastAttempt != nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aWakeDelaysTheCheck() async throws {
        let workspace = NotificationCenter()
        let brew = try makeBrew(update: good())
        let module = makeCheckedModule(brew.url, workspace: workspace)
        module.start()
        await module.waitUntilIdle()

        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        try #require(try await waitUntil { module.checkConditions.wokeAt != nil })
        turnOn()

        let wokeAt = try #require(module.checkConditions.wokeAt)
        #expect(module.checkDecision == .wait(until: wokeAt + 90))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The loop may wake before the notification comes, or the Mac sleep while brew is asked for the date.
    @Test(arguments: [false, true])
    func aSleepIsNoticedWithoutTheNotification(_ duringTheRead: Bool) async throws {
        var timeAsleep = Duration.zero
        let brew = try makeBrew(update: good(), before: "if [ \"$1\" = --cache ]; then \(waitForGate); fi")
        let module = makeCheckedModule(brew.url, timeAsleep: { timeAsleep })
        module.start()
        await module.waitUntilIdle()
        try Data().write(to: gate)
        let start = Date.now

        if !duringTheRead { timeAsleep = .seconds(600) }
        turnOn()
        if duringTheRead {
            try #require(try await waitUntil { brew.calls.count { $0 == "--cache" } == 2 })
            timeAsleep = .seconds(600)
        }
        try FileManager.default.removeItem(at: gate)

        try #require(try await waitUntil { module.checkConditions.wokeAt != nil })
        await module.waitUntilIdle()
        let wokeAt = try #require(module.checkConditions.wokeAt)
        #expect(wokeAt >= start)
        #expect(module.checkDecision == .wait(until: wokeAt + 90))
        #expect(!brew.calls.contains("update"))
        // Noticed by the loop, it does not even ask for the date: one call for the reload, one for the check.
        #expect(brew.calls.count { $0 == "--cache" } == (duringTheRead ? 2 : 1))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    private var prefix: URL { cache.appending(path: "prefix") }
    private var fetchHead: URL { prefix.appending(path: ".git/FETCH_HEAD") }

    private func makeRepository(updated date: Date) throws {
        for folder in ["bin", ".git"] {
            try FileManager.default.createDirectory(
                at: prefix.appending(path: folder), withIntermediateDirectories: true)
        }
        try Data().write(to: fetchHead)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fetchHead.path)
    }

    /// Where the client is says where the repository is.
    private func linkInRepository(_ brew: FakeBrew) throws -> URL {
        let link = prefix.appending(path: "bin/brew")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: brew.url)
        return link
    }

    /// The catalogue from before the setting keeps its old date: the line and the proof follow git's.
    @Test func withoutTheAPITheCheckFollowsGit() async throws {
        let gitDate = oldDate + 86_400
        try makeRepository(updated: gitDate)
        let brew = try makeBrew(
            update: "touch '\(fetchHead.path)'; echo 'Already up-to-date.'",
            others: "config) echo 'HOMEBREW_NO_INSTALL_FROM_API: set' ;;")
        let module = makeCheckedModule(try linkInRepository(brew))
        module.start()
        await module.waitUntilIdle()
        #expect(module.lastUpdate == gitDate)

        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(record.lastFailure == nil)
        #expect(try #require(record.lastAttempt) > gitDate)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}

// MARK: - After a failure

extension HomebrewCheckTests {

    /// The four failures ended with an update made in Terminal: this one is the first of its own.
    @Test func aSuccessMadeElsewhereEndsTheFailuresInARow() async throws {
        let brew = try makeBrew(update: "exit 1")
        var earlier = record
        for minute in 1...4 {
            earlier.record(BrewCheckFailure(reason: .offline, date: oldDate - Double(minute) * 60, lastLines: []))
        }
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(record.failureCount == 1)
        let date = try #require(record.lastAttempt)
        #expect(module.checkDecision == .wait(until: date + 120))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func failuresInARowAddUp() async throws {
        let brew = try makeBrew(update: "exit 1")
        var earlier = record
        earlier.record(BrewCheckFailure(reason: .offline, date: oldDate + 1, lastLines: []))
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(record.failureCount == 2)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// brew ends with an error when one source could not be reached, though it downloaded the catalogue.
    @Test(arguments: [true, false])
    func aFailedCheckThatFoundACatalogueShowsIt(_ hasNewCatalogue: Bool) async throws {
        let brew = try makeBrew(update: (hasNewCatalogue ? "\(good()); " : "") + "exit 1")
        let module = try await startedModule(brew)

        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        let failure = try #require(record.lastFailure)
        let date = try #require(module.lastUpdate)
        #expect((date > oldDate) == hasNewCatalogue)
        #expect(try callsAfterUpdate(brew).contains("outdated --json=v2") == hasNewCatalogue)
        #expect(record.failureCount == 1)
        #expect(module.checkDecision == .wait(until: failure.date + 120))
        module.stop()
        withExtendedLifetime(brew) {}
    }
}

// MARK: - Updated elsewhere: the list is as new as the date

extension HomebrewCheckTests {

    /// Has no update until the gate is removed.
    private var noUpdateYet: String {
        "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then "
            + #"echo '{"formulae": [], "casks": []}'; exit 0; fi"#
    }

    /// 30 hours before now, so that a check is still due.
    private var stillDue: Date { oldDate + 42 * 3_600 }

    @Test(arguments: ["exit 1", "exec sleep 30"])
    func theListFollowsTheDateHoweverTheCheckEnds(_ update: String) async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: update, others: "doctor) exit 0 ;;", before: noUpdateYet)
        let module = try await startedModule(brew)
        try #require(module.outdated.isEmpty && !module.updates.areUnreadable)

        try FileManager.default.removeItem(at: gate)
        try dateCatalogue(stillDue)
        turnOn()
        try await waitForUpdate(brew)
        if update != "exit 1" { module.doctor() }
        await module.waitUntilIdle()

        #expect(module.lastUpdate == stillDue)
        #expect(module.outdated.map(\.name) == ["wget"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theListFollowsTheDateWhenBrewIsBusy() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(update: good(), others: "doctor) exec sleep 30 ;;", before: noUpdateYet)
        let module = try await startedModule(brew)
        module.doctor()
        try #require(try await waitUntil { brew.calls.contains("doctor") })

        try FileManager.default.removeItem(at: gate)
        try dateCatalogue(stillDue)
        turnOn()
        try #require(try await waitUntil { module.checkPostponedAt != nil })

        #expect(module.lastUpdate == stillDue)
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(!brew.calls.contains("update"))
        module.session.cancel()
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    /// The packages could not be read at launch: reading the updates alone would hide it.
    @Test func anUpdateMadeElsewhereRepairsAFailedRead() async throws {
        try Data().write(to: gate)
        let brew = try makeBrew(
            update: good(), before: "if [ \"$1\" = info ] && [ -f '\(gate.path)' ]; then exit 1; fi")
        let module = try await startedModule(brew)
        try #require(module.updates.areUnreadable && module.installed.isEmpty)

        try FileManager.default.removeItem(at: gate)
        let date = oldDate + 71 * 3_600
        try dateCatalogue(date)
        turnOn()
        try #require(try await waitUntil { module.lastUpdate == date })
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(!module.updates.areUnreadable)
        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// `brew upgrade` in Terminal, which may or may not move the catalogue's date: the updates alone would leave the
    /// old version on screen, with nothing to update.
    @Test(arguments: [("exit 1", true), ("Already up-to-date.", true), ("Already up-to-date.", false)])
    func anUpgradeMadeElsewhereShowsTheNewVersion(_ update: String, _ movesTheDate: Bool) async throws {
        let upgraded = cache.appending(path: "upgraded")
        let info = BrewScript.formula("wget", installed: true)
        let brew = try makeBrew(
            update: update == "exit 1" ? update : good(update),
            before: """
                if [ -f '\(upgraded.path)' ]; then case "$1" in
                info) echo '{"formulae": [\(info)], "casks": []}'; exit 0 ;;
                outdated) echo '{"formulae": [], "casks": []}'; exit 0 ;;
                esac; fi
                """)
        let module = try await startedModule(brew)
        try #require(module.installed.map(\.installedVersion) == ["1.24"])

        try Data().write(to: upgraded)
        if movesTheDate { try dateCatalogue(stillDue) }
        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(module.installed.map(\.installedVersion) == ["1"])
        #expect(module.outdated.isEmpty)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// Homebrew was updated one hour ago in Terminal, and the user's reload replaces the one of the check.
    @Test func anUpdateMadeElsewhereCountsWhenItsReloadIsReplaced() async throws {
        let slow = cache.appending(path: "slow")
        let brew = try makeBrew(
            update: good(),
            before: """
                if [ "$1" = outdated ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi
                if [ "$1" = outdated ] && [ -f '\(slow.path)' ]; then sleep 0.5; fi
                """)
        let module = try await startedModule(brew)
        try Data().write(to: gate)
        try dateCatalogue(oldDate + 71 * 3_600)
        turnOn()
        try #require(try await waitUntil { brew.calls.count { $0.hasPrefix("outdated") } == 2 })

        try Data().write(to: slow)
        try FileManager.default.removeItem(at: gate)
        module.reload()
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// No date is known when Homebrew was never updated.
    @Test func aFirstUpdateMadeElsewhereCounts() async throws {
        try FileManager.default.removeItem(at: catalogue)
        try Data().write(to: gate)
        let brew = try makeBrew(update: good(), before: noUpdateYet)
        let module = makeCheckedModule(brew)
        module.start()
        await module.waitUntilIdle()
        try #require(module.lastUpdate == nil && module.outdated.isEmpty)

        try FileManager.default.removeItem(at: gate)
        try Data().write(to: catalogue)
        turnOn()
        try #require(try await waitUntil { module.lastUpdate != nil })
        await module.waitUntilIdle()

        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffWhileTheListIsReadStartsNoCheck() async throws {
        let brew = try makeBrew(
            update: good(), before: "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi")
        let module = try await startedModule(brew)
        var earlier = record
        earlier.record(BrewCheckFailure(reason: .offline, date: oldDate - 60, lastLines: []))
        try Data().write(to: gate)
        try dateCatalogue(stillDue)
        turnOn()
        try #require(try await waitUntil { brew.calls.count { $0.hasPrefix("outdated") } == 2 })

        module.stop()
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("update"))
        // What a check sets back just before it runs.
        #expect(record.failureCount == 1)
        withExtendedLifetime(brew) {}
    }
}

// MARK: - The module turned off, or a read that fails, at each step

extension HomebrewCheckTests {

    /// Cancelled, brew names no cache folder: the date stays, instead of becoming "Never updated".
    @Test func turningTheModuleOffBeforeTheCheckKeepsTheDate() async throws {
        let brew = try makeBrew(
            update: good(), before: "if [ \"$1\" = --cache ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi")
        let module = try await startedModule(brew)
        try Data().write(to: gate)
        turnOn()
        try #require(try await waitUntil { brew.calls.count { $0 == "--cache" } == 2 })

        module.stop()
        await module.waitUntilIdle()

        #expect(module.lastUpdate == oldDate)
        #expect(!brew.calls.contains("update"))
        withExtendedLifetime(brew) {}
    }

    /// The update worked, but nothing proved it yet: this is not a failure.
    @Test func turningTheModuleOffBeforeTheProofRecordsNothing() async throws {
        let brew = try makeBrew(
            update: "touch '\(gate.path)'; \(good())",
            before: "if [ \"$1\" = --cache ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi")
        let module = try await startedModule(brew)
        turnOn()
        try await waitForUpdate(brew)
        try #require(try await waitUntil { brew.calls.last == "--cache" })

        module.stop()
        await module.waitUntilIdle()

        #expect(record.lastAttempt == nil)
        #expect(record.lastFailure == nil)
        withExtendedLifetime(brew) {}
    }

    /// Cancelled, brew names no cache folder, and git's date must not pass for the catalogue's.
    @Test func turningTheModuleOffAfterAFailureKeepsTheDate() async throws {
        try makeRepository(updated: .now - 60)
        let brew = try makeBrew(
            update: "touch '\(gate.path)'; exit 1",
            before: "if [ \"$1\" = --cache ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi")
        let module = makeCheckedModule(try linkInRepository(brew))
        module.start()
        await module.waitUntilIdle()
        try #require(module.lastUpdate == oldDate)
        turnOn()
        try await waitForUpdate(brew)
        try #require(try await waitUntil { brew.calls.last == "--cache" })

        module.stop()
        await module.waitUntilIdle()

        #expect(module.lastUpdate == oldDate)
        withExtendedLifetime(brew) {}
    }

    /// The update the user had joined ends as if they had stopped the check: nothing is kept of it.
    @Test func turningTheModuleOffAfterJoiningKeepsNothing() async throws {
        let brew = try makeBrew(update: "exec sleep 30")
        let module = try await startedModule(brew)
        turnOn()
        try await waitForUpdate(brew)
        module.updateHomebrew()
        try #require(try await waitUntil { module.session.runningWrite == .update })

        module.stop()
        await module.waitUntilIdle()

        #expect(module.checkPostponedAt == nil)
        #expect(record.lastAttempt == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func updatesThatCannotBeReadAfterTheCheckAreSaid() async throws {
        let brew = try makeBrew(
            update: "touch '\(gate.path)'; \(good("Already up-to-date."))",
            before: "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then echo 'Error: boom' >&2; exit 1; fi")
        let module = try await startedModule(brew)
        #expect(!module.updates.areUnreadable)

        turnOn()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(module.updates.areUnreadable)
        #expect(module.session.errorMessage?.hasSuffix("boom") == true)
        #expect(record.lastFailure == nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
