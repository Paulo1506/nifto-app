// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Several reads of the packages at once: which answer shows, and a read that never answers.
extension HomebrewCheckTests {

    enum End: CaseIterable { case duringTheCommand, beforeTheNewAnswer, afterIt }

    private func file(_ name: String) -> URL { cache.appending(path: name) }

    private func hold(_ name: String) -> String {
        "i=0; while [ -f '\(file(name).path)' ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i+1)); done"
    }

    // MARK: Order

    /// Old: started before an upgrade, and so with the packages from before it.
    @Test(arguments: End.allCases, [true, false])
    func anOldReadNeverReplacesTheOneOfTheCommand(_ end: End, _ fails: Bool) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(), others: "upgrade) \(hold("upgrading")); touch '\(upgraded.path)' ;;",
            before: """
                if [ "$1" = outdated ] && [ -f '\(file("armed").path)' ]; then
                  if [ -f '\(upgraded.path)' ]; then \(hold("new"))
                  else \(hold("old")); touch '\(file("ended").path)'
                    \(fails ? "echo 'Error: boom' >&2; exit 1" : "exec echo '{\"formulae\": [], \"casks\": []}'")
                  fi
                fi

                """ + answersOnceUpgraded)
        let module = try await loadedModule(brew, center)
        for name in ["armed", "old", "new", "upgrading"] { try Data().write(to: file(name)) }
        func release(_ name: String) throws { try FileManager.default.removeItem(at: file(name)) }
        func endOldRead() async throws {
            try release("old")
            try #require(try await waitUntil { FileManager.default.fileExists(atPath: file("ended").path) })
            try await Task.sleep(for: .milliseconds(400))
        }
        comeBack(center)
        try #require(try await waitUntil { reads(brew) == [2, 2] })

        module.upgrade([wget])
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
        if end == .duringTheCommand { try await endOldRead() }
        #expect(module.outdated.map(\.name) == ["wget"])
        try release("upgrading")
        try #require(try await waitUntil { reads(brew) == [3, 3] })
        if end == .beforeTheNewAnswer { try await endOldRead() }
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.isBusy)
        #expect(!module.updates.areUnreadable)
        #expect(module.session.errorMessage == nil)
        try release("new")
        #expect(try await waitUntil { module.installed.map(\.installedVersion) == ["1.25"] })
        if end == .afterIt { try await endOldRead() }
        await module.waitUntilIdle()

        #expect(module.installed.map(\.installedVersion) == ["1.25"])
        #expect(!module.updates.areUnreadable)
        #expect(module.session.errorMessage == nil)
        #expect(!module.isBusy)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aQuietReadLeavesTheButtonsOfAReloadDisabled() async throws {
        let brew = try makeBrew(
            update: good(),
            before: """
                if [ "$1" = outdated ] && [ -f '\(file("first").path)' ]; then
                  rm '\(file("first").path)'; \(waitForGate)
                fi
                """)
        let module = try await loadedModule(brew, NotificationCenter())
        try Data().write(to: gate)
        try Data().write(to: file("first"))
        module.reload()
        try #require(try await waitUntil { !FileManager.default.fileExists(atPath: file("first").path) })

        await module.performReload(isQuiet: true)

        #expect(module.isBusy)
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        #expect(!module.isBusy)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// It failed perhaps because brew was updating itself.
    @Test func aReadThatOutlivesAFailedCheckIsMadeAgain() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: "\(waitForGate); exit 1",
            before: """
                if [ "$1" = outdated ] && [ -f '\(file("first").path)' ]; then
                  rm '\(file("first").path)'; \(hold("old")); echo 'Error: boom' >&2; exit 1
                fi
                if [ "$1" = outdated ]; then \(hold("new")); fi
                """)
        let module = try await loadedModule(brew, center)
        try Data().write(to: gate)
        turnOn()
        try await waitForUpdate(brew)
        module.lastPackagesReadStart = .now - .seconds(61)
        for name in ["first", "old", "new"] { try Data().write(to: file(name)) }
        comeBack(center)
        try #require(try await waitUntil { reads(brew) == [2, 2] })

        try FileManager.default.removeItem(at: gate)
        #expect(try await waitUntil { reads(brew) == [3, 3] })
        #expect(!module.isBusy)
        try FileManager.default.removeItem(at: file("new"))
        try FileManager.default.removeItem(at: file("old"))
        await module.waitUntilIdle()

        #expect(!module.updates.areUnreadable)
        #expect(module.session.errorMessage == nil)
        #expect(reads(brew) == [3, 3])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The upgrade stops the check, and its own read follows.
    @Test func anUpgradeThatStopsTheCheckAddsNoRead() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: "exec sleep 20", others: "upgrade) \(hold("upgrading")) ;;",
            before: "if [ \"$1\" = outdated ] && [ -f '\(gate.path)' ]; then \(waitForGate); fi")
        let module = try await loadedModule(brew, center)
        turnOn()
        try await waitForUpdate(brew)
        module.lastPackagesReadStart = .now - .seconds(61)
        try Data().write(to: gate)
        comeBack(center)
        try #require(try await waitUntil { reads(brew) == [2, 2] })

        try Data().write(to: file("upgrading"))
        module.upgrade([wget])
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
        try await Task.sleep(for: .milliseconds(400))
        #expect(reads(brew) == [2, 2])
        try FileManager.default.removeItem(at: gate)
        try FileManager.default.removeItem(at: file("upgrading"))
        await module.waitUntilIdle()

        #expect(reads(brew) == [3, 3])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    // MARK: A read that never answers

    @Test func aReadThatNeverAnswersGivesTheButtonsBack() async throws {
        let brew = try makeBrew(update: good(), before: "if [ \"$1\" = outdated ]; then exec sleep 30; fi")
        let module = makeCheckedModule(brew.url, readTimeLimit: .seconds(2))

        module.reload()
        try #require(try await waitUntil { module.isBusy })
        #expect(try await waitUntil { !module.isBusy })

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.updates.areUnreadable)
        #expect(
            module.session.errorMessage == """
                Nifto could not read the list of updates from Homebrew.
                Homebrew did not answer in time.
                """)
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    /// Every command hangs: one limit in all, not one after the other.
    @Test func aBrewThatNeverAnswersIsLeftAtTheLimit() async throws {
        let brew = try makeBrew(update: good(), before: "if [ -f '\(gate.path)' ]; then exec sleep 30; fi")
        let module = makeCheckedModule(brew.url, readTimeLimit: .seconds(3))
        module.reload()
        await module.waitUntilIdle()
        try #require(module.lastUpdate == oldDate)
        try Data().write(to: gate)
        let start = ContinuousClock.now

        module.reload()
        await module.waitUntilIdle()

        #expect(start.duration(to: .now) < .seconds(5))
        #expect(module.updates.areUnreadable)
        #expect(module.lastUpdate == oldDate)
        #expect(module.session.errorMessage?.hasSuffix("Homebrew did not answer in time.") == true)
        withExtendedLifetime(brew) {}
    }

    // MARK: brew's version

    @Test func theVersionShowsWithoutThePackages() async throws {
        let brew = try makeBrew(update: good(), before: "if [ \"$1\" = info ]; then exit 1; fi")
        let module = makeModule(brew, NotificationCenter())

        module.reload()
        await module.waitUntilIdle()

        #expect(module.updates.areUnreadable)
        #expect(module.brewVersion == "4.6.0")
        withExtendedLifetime(brew) {}
    }

    /// Not the version from before: Homebrew may have been updated since.
    @Test func thePackagesShowWithoutTheVersion() async throws {
        let brew = try makeBrew(
            update: good(), before: "if [ \"$1\" = --version ] && [ -f '\(failing.path)' ]; then exit 1; fi")
        let module = try await loadedModule(brew, NotificationCenter())
        try #require(module.brewVersion == "4.6.0")
        try Data().write(to: failing)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(!module.updates.areUnreadable)
        #expect(module.brewVersion == nil)
        #expect(module.session.errorMessage == nil)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func comingBackShowsTheVersionAfterAnUpdateInTerminal() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(),
            before: """
                if [ "$1" = --version ] && [ -f '\(upgraded.path)' ]; then echo 'Homebrew 9.9.9'; exit 0; fi
                """)
        let module = try await loadedModule(brew, center)
        try Data().write(to: upgraded)

        comeBack(center)

        #expect(try await waitUntil { module.brewVersion == "9.9.9" })
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }
}
