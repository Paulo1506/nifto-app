// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The packages and the updates, read again when Nifto comes back to the front or the Mac wakes.
extension HomebrewCheckTests {

    enum Return: CaseIterable { case activation, wake }

    enum Work: CaseIterable { case doctor, check }

    var upgraded: URL { cache.appending(path: "upgraded") }
    var failing: URL { cache.appending(path: "failing") }

    func reads(_ brew: FakeBrew) -> [Int] {
        [Self.infoCall, Self.outdatedCall].map { call in brew.calls.count { $0 == call } }
    }

    /// `brew upgrade wget` in Terminal: wget is 1.25, and nothing is left to update.
    var answersOnceUpgraded: String {
        #"""
        if [ -f '\#(upgraded.path)' ]; then
          case "$1" in
          info) echo '{"formulae": [{"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null,
            "versions": {"stable": "1.25"}, "installed": [{"version": "1.25", "installed_on_request": true}],
            "outdated": false, "pinned": false}], "casks": []}'; exit 0 ;;
          outdated) echo '{"formulae": [], "casks": []}'; exit 0 ;;
          esac
        fi
        """#
    }

    func holding(_ command: String) -> String { "if [ \"$1\" = \(command) ]; then \(waitForGate); fi\n" }

    func makeModule(_ brew: FakeBrew, _ center: NotificationCenter) -> HomebrewModule {
        makeCheckedModule(brew.url, notifications: center, workspace: center)
    }

    func comeBack(_ center: NotificationCenter, _ kind: Return = .activation) {
        let name =
            switch kind {
            case .activation: NSApplication.didBecomeActiveNotification
            case .wake: NSWorkspace.didWakeNotification
            }
        center.post(name: name, object: nil)
    }

    func loadedModule(_ brew: FakeBrew, _ center: NotificationCenter) async throws -> HomebrewModule {
        let module = makeModule(brew, center)
        module.start()
        await module.waitUntilIdle()
        try #require(module.installed.map(\.installedVersion) == ["1.24"])
        module.lastPackagesReadStart = .now - .seconds(61)
        return module
    }

    // MARK: When

    @Test(arguments: Return.allCases)
    func comingBackShowsAnUpgradeMadeInTerminal(_ kind: Return) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good(), before: answersOnceUpgraded)
        let module = try await loadedModule(brew, center)
        #expect(module.sidebarBadge == 1)
        try Data().write(to: upgraded)

        comeBack(center, kind)
        try #require(try await waitUntil { reads(brew) == [2, 2] })
        await module.waitUntilIdle()

        #expect(module.sidebarBadge == 0)
        #expect(module.installed.map(\.installedVersion) == ["1.25"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: Return.allCases)
    func comingBackWithinAMinuteReadsOnceAtItsEnd(_ kind: Return) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good(), before: answersOnceUpgraded)
        let module = try await loadedModule(brew, center)
        let lastRead = ContinuousClock.now - .seconds(59)
        module.lastPackagesReadStart = lastRead
        try Data().write(to: upgraded)

        comeBack(center, kind)
        comeBack(center, kind)

        try #require(try await waitUntil { module.installed.map(\.installedVersion) == ["1.25"] })
        let wait = try #require(module.lastPackagesReadStart) - lastRead
        #expect(wait >= .seconds(60))
        try await Task.sleep(for: .milliseconds(300))
        #expect(reads(brew) == [2, 2])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func twoReturnsMakeOneDelayedRead() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good())
        let module = try await loadedModule(brew, center)
        // The first would read after 1.8 s, the second after 1 s.
        for age in [58.2, 59.0] {
            module.lastPackagesReadStart = .now - .seconds(age)
            comeBack(center)
            try await Task.sleep(for: .milliseconds(100))
        }

        try #require(try await waitUntil { reads(brew) == [2, 2] })
        module.lastPackagesReadStart = .now - .seconds(61)
        try await Task.sleep(for: .milliseconds(1_200))

        #expect(reads(brew) == [2, 2])
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [true, false])
    func theDelayedReadIsNoLongerMade(_ isModuleOff: Bool) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good())
        let module = try await loadedModule(brew, center)
        module.lastPackagesReadStart = .now - .seconds(59)
        comeBack(center)
        try await Task.sleep(for: .milliseconds(300))

        if isModuleOff {
            module.stop()
        } else {
            // It answers the return as well.
            module.reload()
            await module.waitUntilIdle()
            module.lastPackagesReadStart = .now - .seconds(61)
        }
        let before = reads(brew)
        try await Task.sleep(for: .milliseconds(1_200))

        #expect(reads(brew) == before)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffRightAfterAReturnDelaysNoRead() async throws {
        let brew = try makeBrew(update: good())
        let module = try await loadedModule(brew, NotificationCenter())
        module.lastPackagesReadStart = .now - .seconds(59)

        module.readPackagesQuietly()
        module.stop()
        try await Task.sleep(for: .milliseconds(1_300))

        #expect(reads(brew) == [1, 1])
        withExtendedLifetime(brew) {}
    }

    /// The minute starts with the read, not once it ends.
    @Test func eachReadStartsTheMinute() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good("Already up-to-date."), before: holding("outdated"))
        let module = try await loadedModule(brew, center)
        let old = try #require(module.lastPackagesReadStart)

        for read in [{ self.comeBack(center) }, { module.upgrade([wget]) }, { self.turnOn() }, { module.reload() }] {
            module.lastPackagesReadStart = old
            try Data().write(to: gate)
            read()
            #expect(try await waitUntil { module.lastPackagesReadStart != old })
            try FileManager.default.removeItem(at: gate)
            await module.waitUntilIdle()
        }
        let before = reads(brew)

        comeBack(center)
        try await Task.sleep(for: .milliseconds(300))

        #expect(reads(brew) == before)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The read of the upgrade follows it.
    @Test func comingBackDuringAnUpgradeReadsNothing() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good(), others: "upgrade) \(waitForGate) ;;")
        let module = try await loadedModule(brew, center)
        try Data().write(to: gate)
        module.upgrade([wget])
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })

        comeBack(center)
        try await Task.sleep(for: .milliseconds(300))

        #expect(reads(brew) == [1, 1])
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        #expect(reads(brew) == [2, 2])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// Nothing reads the packages after `doctor`, nor after a check that fails.
    @Test(arguments: Work.allCases)
    func comingBackReadsBesideWorkThatChangesNoPackage(_ work: Work) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: "\(waitForGate); exit 1", others: "doctor) \(waitForGate) ;;", before: answersOnceUpgraded)
        let module = try await loadedModule(brew, center)
        try Data().write(to: gate)
        switch work {
        case .doctor:
            module.doctor()
            try #require(try await waitUntil { brew.calls.contains("doctor") })
        case .check:
            turnOn()
            try await waitForUpdate(brew)
        }
        module.lastPackagesReadStart = .now - .seconds(61)
        try Data().write(to: upgraded)

        comeBack(center)

        #expect(try await waitUntil { module.installed.map(\.installedVersion) == ["1.25"] })
        #expect(module.session.isRunning || module.session.backgroundState == .checking)
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func comingBackWithTheModuleOffReadsNothing() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good())
        let module = try await loadedModule(brew, center)

        module.stop()
        comeBack(center)
        try await Task.sleep(for: .milliseconds(300))

        #expect(reads(brew) == [1, 1])
        withExtendedLifetime(brew) {}
    }

    // MARK: Meanwhile

    @Test func theReadDisablesNothing() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good(), before: holding("outdated"))
        let module = try await loadedModule(brew, center)
        try Data().write(to: gate)

        comeBack(center)
        try #require(try await waitUntil { reads(brew) == [2, 2] })

        #expect(!module.isBusy)
        #expect(!module.upgradable.isEmpty)
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// `brew tap` in Terminal: the packages are read again within the minute, brew may now show or hide some.
    @Test func aSourceChangedInTerminalDisablesNothing() async throws {
        let brew = try makeBrew(
            update: good(),
            others: """
                tap-info) if [ -f '\(upgraded.path)' ]; then echo '\(SourcesBrew.tap("a/b"))'; else echo '[]'; fi ;;
                trust) echo '\(SourcesBrew.trust())' ;;
                """, before: holding("outdated") + answersOnceUpgraded)
        let module = try await loadedModule(brew, NotificationCenter())
        module.readSources()
        await module.waitUntilIdle()
        #expect(reads(brew) == [1, 1])
        try Data().write(to: upgraded)
        try Data().write(to: gate)

        module.readSources()
        try #require(try await waitUntil { brew.calls.count { $0 == Self.infoCall } == 2 })

        #expect(!module.isBusy)
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        #expect(module.installed.map(\.installedVersion) == ["1.25"])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// Held at each of its waits in turn.
    @Test(arguments: ["outdated --json=v2", "info --json=v2 --formula foo", "--cache"])
    func aCommandThatChangesNoPackageLeavesTheRead(_ held: String) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(), others: "doctor) exit 0 ;;",
            before: """
                if [ -f '\(upgraded.path)' ]; then
                  if [ "$*" = '\(held)' ]; then \(waitForGate); fi
                  case "$*" in
                  'list --formula'*) printf 'wget\\nfoo\\n'; exit 0 ;;
                  'info --json=v2 --formula foo') echo 'Error: Refusing to load foo.' >&2; exit 1 ;;
                  esac
                fi
                \(answersOnceUpgraded)
                """)
        let module = try await loadedModule(brew, center)
        let date = oldDate + 3_600
        try dateCatalogue(date)
        try Data().write(to: upgraded)
        try Data().write(to: gate)
        let calls = brew.calls.count { $0 == held }
        comeBack(center)
        try #require(try await waitUntil { brew.calls.count { $0 == held } == calls + 1 })
        // The other answers have come: only this one is held.
        try await Task.sleep(for: .milliseconds(300))

        module.doctor()
        try #require(try await waitUntil { module.doctorResult == .healthy })

        #expect(!module.isBusy)
        #expect(module.installed.map(\.installedVersion) == ["1.24"])
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.hidden.isEmpty)
        #expect(module.lastUpdate == oldDate)
        #expect(module.session.errorMessage == nil)

        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.installed.map(\.installedVersion) == ["1.25"])
        #expect(module.outdated.isEmpty)
        #expect(module.hidden.map(\.ref.name) == ["foo"])
        #expect(module.lastUpdate == date)
        #expect(reads(brew) == [2, 2])
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffDuringTheReadShowsNothing() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(update: good(), before: holding("--cache") + answersOnceUpgraded)
        let module = try await loadedModule(brew, center)
        try Data().write(to: upgraded)
        try Data().write(to: gate)
        let calls = brew.calls.count { $0 == "--cache" }
        comeBack(center)
        try #require(try await waitUntil { brew.calls.count { $0 == "--cache" } == calls + 1 })

        module.stop()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.installedVersion) == ["1.24"])
        #expect(module.lastUpdate == oldDate)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// The page reads the services too, just before: a quiet read that fails must not cost its answer.
    @Test(arguments: [true, false])
    func theServicesOfThePageAreKept(_ isDuringACommand: Bool) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(), others: "doctor) \(waitForGate) ;;",
            before: """
                if [ "$1" = services ]; then
                  if [ -f '\(failing.path)' ]; then sleep 0.5; echo '[]'; exit 0; else exit 1; fi
                fi
                if [ "$1" = info ] && [ -f '\(failing.path)' ]; then sleep 0.2; exit 1; fi
                """)
        let module = try await loadedModule(brew, center)
        guard case .unreadable = module.services.content else {
            Issue.record("The services were read too early")
            return
        }
        try Data().write(to: failing)
        try Data().write(to: gate)

        module.readServices()
        let calls = brew.calls.count { $0.hasPrefix("services") }
        try #require(try await waitUntil { brew.calls.count { $0.hasPrefix("services") } > calls })
        comeBack(center)
        try #require(try await waitUntil { reads(brew) == [2, 2] })
        if isDuringACommand { module.doctor() }

        #expect(
            try await waitUntil {
                if case .read = module.services.content { true } else { false }
            })
        try FileManager.default.removeItem(at: gate)
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    // MARK: A read that fails

    @Test(arguments: ["info", "outdated"])
    func aFailedReadKeepsTheErrorOfTheCommand(_ read: String) async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(), others: "doctor) echo 'Error: no doctor' >&2; exit 2 ;;",
            before: "if [ \"$1\" = \(read) ] && [ -f '\(failing.path)' ]; then echo 'Error: boom' >&2; exit 1; fi")
        let module = try await loadedModule(brew, center)
        module.doctor()
        await module.waitUntilIdle()
        let message = try #require(module.session.errorMessage)
        try Data().write(to: failing)

        comeBack(center)
        #expect(try await waitUntil { module.updates.areUnreadable })
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == message)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedReadIsSaid() async throws {
        let center = NotificationCenter()
        let brew = try makeBrew(
            update: good(),
            before: "if [ \"$1\" = info ] && [ -f '\(failing.path)' ]; then echo 'Error: boom' >&2; exit 1; fi")
        let module = try await loadedModule(brew, center)
        try Data().write(to: failing)

        comeBack(center)
        #expect(try await waitUntil { module.updates.areUnreadable })
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == "Nifto could not get this information from Homebrew.\nboom")
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
