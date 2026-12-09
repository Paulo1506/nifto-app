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

    /// A fresh, empty defaults domain per test, deleted after it.
    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    @Test func reloadLoadsInstalledAndOutdatedPackages() async throws {
        let brew = try FakeBrew(Self.brewScript())
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.brewVersion == "4.6.0")
        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(module.statusBadge != nil)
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

        #expect(module.session.errorMessage?.contains("depend on this one") == true)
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

    /// Turning the module back on creates a new instance: it must read the settings saved
    /// by the previous one.
    @Test func settingsSurviveTurningTheModuleOffAndOn() {
        let defaults = store.defaults
        let first = HomebrewModule(client: BrewClient(executable: URL(filePath: "/nonexistent")), defaults: defaults)
        first.pruneAllCache = true
        first.stop()

        let second = HomebrewModule(client: BrewClient(executable: URL(filePath: "/nonexistent")), defaults: defaults)
        #expect(second.pruneAllCache == true)
    }

    @Test func turningTheModuleOffCancelsWithoutAnError() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        // Wait until brew itself runs (it logs its call), so `stop()` interrupts a live process.
        for _ in 0..<500 where !brew.calls.contains("upgrade --formula wget") {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(module.session.runningCommand != nil)
        module.stop()
        await module.waitUntilIdle()

        #expect(module.session.runningCommand == nil)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// A reload runs its own brew commands: turning the module off must stop them too,
    /// not leave them running in the background.
    @Test func turningTheModuleOffStopsAReloadInProgress() async throws {
        let brew = try FakeBrew("sleep 30")
        let module = makeModule(brew)
        let start = ContinuousClock.now

        module.reload()
        for _ in 0..<10_000 where !module.isLoading { await Task.yield() }
        try #require(module.isLoading)
        module.stop()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(!module.isBusy)
        #expect(!module.isReloading)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Package actions

    /// After a successful upgrade, install or uninstall, the lists must show the new state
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
        module.pruneAllCache = pruneAll
        module.previewCleanup()  // the user sees the analysis before cleaning up
        await module.waitUntilIdle()
        let start = brew.calls.count

        module.cleanup()
        await module.waitUntilIdle()

        let calls = brew.calls[start...]
        #expect(calls.first == (pruneAll ? "cleanup --prune=all" : "cleanup"))
        #expect(!calls.contains("autoremove"))  // the analysis listed no unused dependency
        #expect(calls.contains("cleanup --dry-run"))  // the analysis on screen is refreshed after it
        #expect(!calls.contains("info --json=v2 --installed"))  // no package changed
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

    // MARK: Search

    /// A search lists what is not installed, with details fetched for each kind (one call per
    /// kind); what is installed is already in the list.
    @Test func searchFetchesTheDetailsOfWhatIsNotInstalled() async throws {
        let brew = try FakeBrew(
            Self.brewScript(
                #"""
                search) case "$2" in
                  --formula) printf 'wget\nwget2\n' ;;
                  --cask) echo 'wget-gui' ;;
                  esac ;;
                """#,
                before: #"""
                    if [ "$1" = info ] && [ "$3" = --formula ]; then
                      echo '{"formulae": [{"name": "wget2", "full_name": "wget2", "desc": "Successor",
                        "homepage": null, "versions": {"stable": "2.2"}, "installed": []}], "casks": []}'; exit 0
                    fi
                    if [ "$1" = info ] && [ "$3" = --cask ]; then
                      echo '{"formulae": [], "casks": [{"token": "wget-gui", "full_token": "wget-gui",
                        "name": ["Wget GUI"], "desc": null, "homepage": null, "version": "3", "installed": null}]}'
                      exit 0
                    fi
                    """#))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()

        module.search("wget")
        await module.waitUntilIdle()

        let results = try #require(module.searchResults)
        #expect(results.query == "wget")
        #expect(results.packages.map(\.name) == ["wget2", "wget-gui"])
        // Only the names not installed are looked up: wget is installed.
        #expect(brew.calls.contains("info --json=v2 --formula wget2"))
        #expect(brew.calls.contains("info --json=v2 --cask wget-gui"))
        withExtendedLifetime(brew) {}
    }

    /// A name brew cannot describe (e.g. from a tap it refuses to load) still shows.
    @Test func aResultWithoutDetailsStillShows() async throws {
        let brew = try FakeBrew(
            Self.brewScript(
                #"""
                search) case "$2" in --formula) echo 'mytap/tools/thing' ;; esac ;;
                """#,
                before: #"""
                    if [ "$1" = info ] && [ "$3" = --formula ]; then
                      echo 'Error: Refusing to load formula from untrusted tap mytap/tools.' >&2; exit 1
                    fi
                    """#))
        let module = makeModule(brew)

        module.search("thing")
        await module.waitUntilIdle()

        #expect(module.searchResults?.packages.map(\.name) == ["mytap/tools/thing"])
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// Results must not stay on screen under a query they do not match (e.g. one character).
    @Test func anInvalidQueryClearsTheResults() async throws {
        let brew = try FakeBrew(Self.brewScript(#"search) if [ "$2" = --formula ]; then echo "$3"; fi ;;"#))
        let module = makeModule(brew)
        module.search("wget")
        await module.waitUntilIdle()
        try #require(module.searchResults != nil)

        module.search("w")
        await module.waitUntilIdle()

        #expect(module.searchResults == nil)
        #expect(brew.calls.filter { $0.hasPrefix("search") }.count == 2)  // only the valid query ran
        withExtendedLifetime(brew) {}
    }

    /// Search results mark what is installed: a formula and a cask can share a name, and a
    /// cask may be listed under its display name.
    @Test func isInstalledMatchesKindAndDisplayName() async throws {
        let brew = try FakeBrew(
            #"""
            case "$1" in
            --version) echo 'Homebrew 4.6.0' ;;
            info) echo '{"formulae": [{"name": "wget", "full_name": "wget", "desc": null, "homepage": null,
              "versions": {"stable": "1.25"}, "installed": [{"version": "1.25"}], "outdated": false, "pinned": false}],
              "casks": [{"token": "android-studio", "full_token": "android-studio", "name": ["Android Studio"],
              "desc": null, "homepage": null, "version": "1", "installed": "1", "outdated": false}]}' ;;
            outdated) echo '{"formulae": [], "casks": []}' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        try #require(module.installed.count == 2)

        #expect(module.isInstalled("wget", kind: .formula))
        #expect(!module.isInstalled("wget", kind: .cask))
        #expect(module.isInstalled("android-studio", kind: .cask))
        #expect(module.isInstalled("Android Studio", kind: .cask))
        #expect(!module.isInstalled("android-studio", kind: .formula))
        #expect(!module.isInstalled("curl", kind: .formula))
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
    case upgrade, install, uninstall

    var testDescription: String { "\(self)" }

    /// The brew call the action must make for wget.
    var expectedCall: String { "\(self) --formula wget" }

    @MainActor
    func run(on module: HomebrewModule) async {
        switch self {
        case .upgrade: module.upgrade([wget])
        case .install: module.install(wget)
        case .uninstall: await uninstallWget(module)
        }
        await module.waitUntilIdle()
    }
}
