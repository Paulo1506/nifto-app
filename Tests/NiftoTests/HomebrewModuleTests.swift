// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("HomebrewModule", .serialized, .timeLimit(.minutes(1)))
struct HomebrewModuleTests {

    @Test func reloadLoadsInstalledAndOutdatedPackages() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated())
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.brewVersion == "4.6.0")
        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.statusBadge == "1 update available")
        #expect(module.sidebarBadge == 1)
        #expect(!module.isBusy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func doctorWithWarningsIsNotAFailure() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated("doctor) echo 'Warning: Some installed formulae are deprecated.'; exit 1 ;;"))
        let module = makeModule(brew)

        module.doctor()
        await module.waitUntilIdle()

        #expect(module.doctorResult == .foundPossibleProblems)
        #expect(module.session.errorMessage == nil)
        #expect(module.session.output.text.contains("deprecated"))
        withExtendedLifetime(brew) {}
    }

    @Test func doctorWithNothingToReportSaysSo() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("doctor) echo 'Your system is ready to brew.' ;;"))
        let module = makeModule(brew)

        module.doctor()
        await module.waitUntilIdle()

        #expect(module.doctorResult == .healthy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aKnownFailureIsExplained() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                "uninstall) echo 'Error: Refusing to uninstall because it is required by curl' >&2; exit 1 ;;")
        )
        let module = makeModule(brew)

        await uninstallWget(module)

        #expect(module.session.errorMessage?.contains("depend on were not removed") == true)
        #expect(module.session.runningCommand == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func anInvalidNameIsRefusedWithoutRunningBrew() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("brew-ran-\(UUID().uuidString)")
        let brew = try FakeBrew("touch '\(marker.path)'")
        let module = makeModule(brew)

        module.install(BrewPackageRef(name: "-rf", kind: .formula))
        await module.waitUntilIdle()

        #expect(module.session.errorMessage?.contains("does not accept") == true)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        withExtendedLifetime(brew) {}
    }

    @Test func onlyOneCommandRunsAtATime() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 1 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        module.doctor()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage?.contains("Another Homebrew command") == true)
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffCancelsWithoutAnError() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        // Wait until brew itself runs (it logs its call), so `stop()` interrupts a live process.
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
        module.stop()
        await module.waitUntilIdle()

        #expect(module.session.runningCommand == nil)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffStopsTheBrewOfAReload() async throws {
        let brew = try FakeBrew("sleep 30")
        let module = makeModule(brew)

        module.reload()
        // brew logs its call when it starts: the stop reaches a running process.
        try #require(try await waitUntil { brew.calls.contains("--version") })
        let start = ContinuousClock.now
        module.stop()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(!module.isBusy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Quitting

    @Test func quittingDuringAnUpgradeAsksFirst() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)
        #expect(module.quitQuestion == nil)

        module.upgrade([wget])
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })

        let question = try #require(module.quitQuestion)
        #expect(question.title == "Stop upgrading wget?")
        #expect(question.message.hasPrefix("Nifto stops the command first, as Control-C does in Terminal, then quits."))
        #expect(question.message.hasSuffix("wget may stay at its current version. Upgrade it again later."))
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    @Test func quittingWhileAddingASourceAsks() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("tap) sleep 30 ;;"))
        let module = makeModule(brew)
        let write = try BrewWrite.addSource("acme/x", remote: nil)

        async let outcome = module.session.run(write)
        try #require(try await waitUntil { brew.calls.contains("tap acme/x") })

        let question = try #require(module.quitQuestion)
        #expect(question.title == "Stop adding acme/x?")
        #expect(question.message.hasPrefix("Nifto stops the command first, as Control-C does in Terminal, then quits."))
        #expect(question.message.hasSuffix("unless Homebrew had already finished downloading it."))
        module.session.cancel()
        _ = await outcome
        withExtendedLifetime(brew) {}
    }

    @Test func quittingDuringAHealthCheckDoesNotAsk() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("doctor) sleep 30 ;;"))
        let module = makeModule(brew)

        module.doctor()
        try #require(try await waitUntil { brew.calls.contains("doctor") })

        #expect(module.session.isRunning)
        #expect(module.quitQuestion == nil)
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    @Test func quittingWaitsUntilBrewHasCleanedUp() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated("upgrade) trap 'echo cleaning; sleep 0.5; exit 130' INT; echo ready; sleep 30 ;;"))
        let module = makeModule(brew)
        module.upgrade([wget])
        try #require(try await waitUntil { module.session.output.text.contains("ready") })

        await module.stopForQuit()

        #expect(!module.session.isRunning)
        #expect(module.session.output.text.contains("cleaning"))
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Package actions

    @Test(arguments: PackageAction.allCases)
    func aSuccessfulPackageCommandReloadsTheLists(_ action: PackageAction) async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated())
        let module = makeModule(brew)

        await action.run(on: module)

        #expect(module.session.errorMessage == nil)
        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.outdated.map(\.name) == ["wget"])
        let command = try #require(brew.calls.firstIndex(of: action.expectedCall))
        #expect(brew.calls[command...].contains("info --json=v2 --installed"))
        withExtendedLifetime(brew) {}
    }

    @Test func theOutputStartsWithTheCommandLine() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) echo 'Upgrading wget' ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(module.session.output.text.contains("$ brew upgrade --formula wget\nUpgrading wget"))
        withExtendedLifetime(brew) {}
    }

    @Test func aNewCommandClearsThePreviousError() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                "uninstall) echo 'Error: Refusing to uninstall because it is required by curl' >&2; exit 1 ;;")
        )
        let module = makeModule(brew)
        await uninstallWget(module)
        try #require(module.session.errorMessage != nil)

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [true, false])
    func cleanupPrunesTheWholeCacheOnlyWhenAsked(_ pruneAll: Bool) async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated())
        let module = makeModule(brew)
        module.previewCleanup()  // the user sees the analysis before cleaning up
        await module.waitUntilIdle()
        let start = brew.calls.count

        module.cleanup(pruneAllCache: pruneAll)
        await module.waitUntilIdle()

        let calls = brew.calls[start...]
        #expect(calls.first == (pruneAll ? "cleanup --prune=all" : "cleanup"))
        #expect(!calls.contains { $0.hasPrefix("uninstall") })  // the analysis listed no unused dependency
        #expect(calls.contains("cleanup --dry-run"))  // the analysis on screen is refreshed after it
        #expect(calls.contains("cleanup --dry-run --prune=all"))  // both of them
        #expect(!calls.contains("info --json=v2 --installed"))  // no package changed
        withExtendedLifetime(brew) {}
    }

    @Test func onlyDownloadedFilesStillLeaveSomethingToCleanUp() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                #"""
                cleanup) if [ "$3" = --prune=all ]; then
                  echo 'Would remove: /cache/wget--1.24.tar.gz (2MB)'
                  echo '==> This operation would free approximately 2MB of disk space.'; fi ;;
                """#))
        let module = makeModule(brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(module.cleanupPreview?.items.isEmpty == true)
        #expect(module.fullCleanupPreview?.freedSpace == "2MB")
        #expect(module.hasCleanupWork)
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedReadLeavesNoHalfAnalysis() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(#"cleanup) if [ "$3" = --prune=all ]; then echo 'Error: boom' >&2; exit 1; fi ;;"#))
        let module = makeModule(brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage != nil)
        #expect(module.cleanupPreview == nil)
        #expect(module.fullCleanupPreview == nil)
        #expect(module.autoremovePreview == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func anEmptyCacheLeavesNothingToCleanUp() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated())
        let module = makeModule(brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(module.fullCleanupPreview != nil)
        #expect(!module.hasCleanupWork)
        withExtendedLifetime(brew) {}
    }

    // MARK: Updating Homebrew

    @Test func updateHomebrewRefreshesTheCatalogueThenTheLists() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("update) echo 'Already up-to-date.' ;;"))
        let module = makeModule(brew)

        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(brew.calls.first == "update")
        #expect(brew.calls.dropFirst().contains("outdated --json=v2"))
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.session.errorMessage == nil)
        #expect(!module.isUpdatingHomebrew)
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedUpdateKeepsItsErrorAndReloads() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated("update) echo 'fatal: unable to access github.com' >&2; exit 1 ;;"))
        let module = makeModule(brew)

        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(brew.calls.first == "update")
        #expect(brew.calls.dropFirst().contains("outdated --json=v2"))
        #expect(module.session.errorMessage?.contains("code 1") == true)
        #expect(!module.isUpdatingHomebrew)
        withExtendedLifetime(brew) {}
    }
}

@MainActor
func uninstallWget(_ module: HomebrewModule) async {
    module.reload()
    await module.waitUntilIdle()
    module.prepareUninstall(["formula:wget"])
    await module.waitUntilIdle()
    module.confirmUninstall(includingNeeded: true)
    await module.waitUntilIdle()
}

enum PackageAction: CaseIterable, CustomTestStringConvertible {
    case upgrade, install, uninstall, pin, unpin

    var testDescription: String { "\(self)" }

    var expectedCall: String { "\(self) --formula wget" }

    @MainActor
    func run(on module: HomebrewModule) async {
        switch self {
        case .upgrade: module.upgrade([wget])
        case .install: module.install(wget)
        case .uninstall: await uninstallWget(module)
        case .pin: module.pin([wget])
        case .unpin: module.unpin([wget])
        }
        await module.waitUntilIdle()
    }
}
