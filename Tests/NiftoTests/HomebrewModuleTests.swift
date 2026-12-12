// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The module's state machine, driven by a fake brew script.
@MainActor
@Suite("HomebrewModule", .serialized, .timeLimit(.minutes(1)))
struct HomebrewModuleTests {

    /// Answers the read commands like a real brew with one outdated formula (wget).
    /// `extra` handles the other subcommands (`case` branches); `before` runs first, to
    /// answer some calls differently (it must `exit` when it answers).
    static func brewScript(_ extra: String = "", before: String = "") -> String {
        before + "\n" + #"""
            case "$1" in
            --version) echo 'Homebrew 4.6.0' ;;
            info) echo '{"formulae": [{"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null,
              "versions": {"stable": "1.25"}, "installed": [{"version": "1.24", "installed_on_request": true}],
              "outdated": true, "pinned": false}], "casks": []}' ;;
            outdated) echo '{"formulae": [{"name": "wget", "installed_versions": ["1.24"],
              "current_version": "1.25", "pinned": false}], "casks": []}' ;;
            """# + extra + "\nesac"
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url))
    }

    @Test func reloadLoadsInstalledAndOutdatedPackages() async throws {
        let brew = try FakeBrew(Self.brewScript())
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
            Self.brewScript("doctor) echo 'Warning: Some installed formulae are deprecated.'; exit 1 ;;"))
        let module = makeModule(brew)

        module.doctor()
        await module.waitUntilIdle()

        // A result, shown on the page: not an error in the banner.
        #expect(module.doctorResult == .foundPossibleProblems)
        #expect(module.session.errorMessage == nil)
        #expect(module.session.output.text.contains("deprecated"))
        withExtendedLifetime(brew) {}
    }

    @Test func doctorWithNothingToReportSaysSo() async throws {
        let brew = try FakeBrew(Self.brewScript("doctor) echo 'Your system is ready to brew.' ;;"))
        let module = makeModule(brew)

        module.doctor()
        await module.waitUntilIdle()

        #expect(module.doctorResult == .healthy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aKnownFailureIsExplained() async throws {
        let brew = try FakeBrew(
            Self.brewScript(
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
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 1 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        module.doctor()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage?.contains("Another Homebrew command") == true)
        withExtendedLifetime(brew) {}
    }

    @Test func turningTheModuleOffCancelsWithoutAnError() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 30 ;;"))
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

    /// A reload runs its own brew commands: turning the module off must stop them too,
    /// not leave them running in the background.
    @Test func turningTheModuleOffStopsTheBrewOfAReload() async throws {
        let brew = try FakeBrew("sleep 30")
        let module = makeModule(brew)
        let start = ContinuousClock.now

        module.reload()
        // brew logs its call when it starts: the stop reaches a running process.
        try #require(try await waitUntil { brew.calls.contains("--version") })
        module.stop()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(!module.isBusy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Quitting

    /// Quitting during a command that may leave something half done asks first, naming it.
    @Test func quittingDuringAnUpgradeAsksFirst() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 30 ;;"))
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

    /// A health check changes nothing: Nifto stops it and quits without asking.
    @Test func quittingDuringAHealthCheckDoesNotAsk() async throws {
        let brew = try FakeBrew(Self.brewScript("doctor) sleep 30 ;;"))
        let module = makeModule(brew)

        module.doctor()
        try #require(try await waitUntil { brew.calls.contains("doctor") })

        #expect(module.session.isRunning)
        #expect(module.quitQuestion == nil)
        module.stop()
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    /// Nifto quits only once brew has ended: brew gets the interrupt, as with Control-C, and
    /// finishes its cleanup first. Without it, brew ran on alone after Nifto quit.
    @Test func quittingWaitsUntilBrewHasCleanedUp() async throws {
        let brew = try FakeBrew(
            Self.brewScript("upgrade) trap 'echo cleaning; sleep 0.5; exit 130' INT; echo ready; sleep 30 ;;"))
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

    /// After a successful upgrade, install, uninstall, pin or unpin, the lists must show the new state
    /// without the user pressing Reload.
    @Test(arguments: PackageAction.allCases)
    func aSuccessfulPackageCommandReloadsTheLists(_ action: PackageAction) async throws {
        let brew = try FakeBrew(Self.brewScript())
        let module = makeModule(brew)

        await action.run(on: module)

        #expect(module.session.errorMessage == nil)
        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.outdated.map(\.name) == ["wget"])
        // The command ran, then the lists were read again.
        let command = try #require(brew.calls.firstIndex(of: action.expectedCall))
        #expect(brew.calls[command...].contains("info --json=v2 --installed"))
        withExtendedLifetime(brew) {}
    }

    /// The output panel shows which command produced the lines below it.
    @Test func theOutputStartsWithTheCommandLine() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) echo 'Upgrading wget' ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(module.session.output.text.contains("$ brew upgrade --formula wget\nUpgrading wget"))
        withExtendedLifetime(brew) {}
    }

    /// An old error must not stay on screen once a new command has worked.
    @Test func aNewCommandClearsThePreviousError() async throws {
        let brew = try FakeBrew(
            Self.brewScript(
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

    /// "Delete every downloaded file" is opt-in: `--prune=all` is passed only when it is on.
    @Test(arguments: [true, false])
    func cleanupPrunesTheWholeCacheOnlyWhenAsked(_ pruneAll: Bool) async throws {
        let brew = try FakeBrew(Self.brewScript())
        let module = makeModule(brew)
        module.previewCleanup()  // the user sees the analysis before cleaning up
        await module.waitUntilIdle()
        let start = brew.calls.count

        module.cleanup(pruneAllCache: pruneAll)
        await module.waitUntilIdle()

        let calls = brew.calls[start...]
        #expect(calls.first == (pruneAll ? "cleanup --prune=all" : "cleanup"))
        #expect(!calls.contains("autoremove"))  // the analysis listed no unused dependency
        #expect(calls.contains("cleanup --dry-run"))  // the analysis on screen is refreshed after it
        #expect(calls.contains("cleanup --dry-run --prune=all"))  // both of them
        #expect(!calls.contains("info --json=v2 --installed"))  // no package changed
        withExtendedLifetime(brew) {}
    }

    /// Nothing old to remove, but a full cache: "Clean Up…" still opens, since the
    /// confirmation offers to delete every downloaded file.
    @Test func onlyDownloadedFilesStillLeaveSomethingToCleanUp() async throws {
        let brew = try FakeBrew(
            Self.brewScript(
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

    /// One of the three reads fails: the error shows, and no half-read analysis replaces the
    /// one on screen.
    @Test func aFailedReadLeavesNoHalfAnalysis() async throws {
        let brew = try FakeBrew(
            Self.brewScript(#"cleanup) if [ "$3" = --prune=all ]; then echo 'Error: boom' >&2; exit 1; fi ;;"#))
        let module = makeModule(brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage != nil)
        #expect(module.cleanupPreview == nil)
        #expect(module.fullCleanupPreview == nil)
        #expect(module.autoremovePreview == nil)
        withExtendedLifetime(brew) {}
    }

    /// Nothing at all: the button stays off.
    @Test func anEmptyCacheLeavesNothingToCleanUp() async throws {
        let brew = try FakeBrew(Self.brewScript())
        let module = makeModule(brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(module.fullCleanupPreview != nil)
        #expect(!module.hasCleanupWork)
        withExtendedLifetime(brew) {}
    }

    // MARK: Updating Homebrew

    /// One button: `brew update` (Homebrew and its catalogue), then the lists are read again,
    /// so the updates shown are measured against the fresh catalogue.
    @Test func updateHomebrewRefreshesTheCatalogueThenTheLists() async throws {
        let brew = try FakeBrew(Self.brewScript("update) echo 'Already up-to-date.' ;;"))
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

    /// A failed `brew update` may still have updated part of Homebrew: the lists are read
    /// again (they show what is really there), and the error stays on screen.
    @Test func aFailedUpdateKeepsItsErrorAndReloads() async throws {
        let brew = try FakeBrew(Self.brewScript("update) echo 'fatal: unable to access github.com' >&2; exit 1 ;;"))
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

let wget = BrewPackageRef(name: "wget", kind: .formula)

/// Selects wget, prepares its removal, then confirms it, as the user would.
@MainActor
func uninstallWget(_ module: HomebrewModule) async {
    module.reload()
    await module.waitUntilIdle()
    module.prepareUninstall(["formula:wget"])
    await module.waitUntilIdle()
    module.confirmUninstall(includingNeeded: true)
    await module.waitUntilIdle()
}

/// The package commands, to run the same checks on each.
enum PackageAction: CaseIterable, CustomTestStringConvertible {
    case upgrade, install, uninstall, pin, unpin

    var testDescription: String { "\(self)" }

    /// The brew call the action must make for wget.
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
