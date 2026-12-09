// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The single Homebrew screen: what the list shows, in which order, and what uninstalling
/// and cleaning up actually run.
@MainActor
@Suite("Homebrew package list", .serialized, .timeLimit(.minutes(1)))
struct HomebrewPackageListTests {

    /// Three installed formulae: wget (an update is available), jq (installed by the user)
    /// and libuv (a dependency), which node needs. Searching "lib" finds libuv and libev.
    private static let script = #"""
        if [ "$1" = info ] && [ "$3" = --formula ]; then
          echo '{"formulae": [{"name": "libev", "full_name": "libev", "desc": "Event loop", "homepage": null,
            "versions": {"stable": "4.33"}, "installed": []}], "casks": []}'; exit 0
        fi
        case "$1" in
        --version) echo 'Homebrew 4.6.0' ;;
        info) echo '{"formulae": [
          {"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null, "versions": {"stable": "1.25"},
           "installed": [{"version": "1.24", "installed_on_request": true}], "outdated": true, "pinned": false},
          {"name": "jq", "full_name": "jq", "desc": "JSON processor", "homepage": null, "versions": {"stable": "1.8"},
           "installed": [{"version": "1.8", "installed_on_request": true}], "outdated": false, "pinned": false},
          {"name": "libuv", "full_name": "libuv", "desc": "Async I/O", "homepage": null, "versions": {"stable": "1.5"},
           "installed": [{"version": "1.5", "installed_on_request": false}], "outdated": false, "pinned": false}],
          "casks": []}' ;;
        outdated) echo '{"formulae": [{"name": "wget", "installed_versions": ["1.24"],
          "current_version": "1.25", "pinned": false}], "casks": []}' ;;
        search) if [ "$2" = --formula ]; then printf 'libuv\nlibev\n'; fi ;;
        uses) if [ "$4" = libuv ]; then echo 'node'; fi ;;
        autoremove) if [ "$2" = --dry-run ]; then printf '==> Would autoremove 1 unneeded formula:\nc-ares\n'; fi ;;
        esac
        """#

    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func loadedModule(_ brew: FakeBrew) async -> HomebrewModule {
        let module = HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
        module.reload()
        await module.waitUntilIdle()
        return module
    }

    // MARK: The list

    /// What needs attention comes first: updates, then what the user installed, then dependencies.
    @Test func rowsAreSortedByState() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        let rows = module.rows(query: "", filter: .all)

        #expect(rows.map(\.package.name) == ["wget", "jq", "libuv"])
        #expect(rows.map(\.state) == [.updateAvailable, .installed, .dependency])
        #expect(rows.first?.newVersion == "1.25")
        withExtendedLifetime(brew) {}
    }

    @Test func theUpdatesFilterKeepsOnlyUpdates() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        #expect(module.rows(query: "", filter: .updates).map(\.package.name) == ["wget"])
        #expect(module.sidebarBadge == 1)
        withExtendedLifetime(brew) {}
    }

    /// One list, not two pages: a search shows the matching installed packages and, after
    /// them, what is not installed yet. Installed packages found by brew appear only once.
    @Test func aSearchMergesInstalledAndNotInstalledPackages() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        module.search("lib")
        await module.waitUntilIdle()
        let rows = module.rows(query: "lib", filter: .all)

        #expect(rows.map(\.package.name) == ["libuv", "libev"])
        #expect(rows.map(\.state) == [.dependency, .notInstalled])
        #expect(rows.last?.version == "4.33")
        withExtendedLifetime(brew) {}
    }

    /// Results belong to their query: while the user types on, old results must not show
    /// under the new query.
    @Test func resultsOfAnotherQueryAreNotShown() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.search("lib")
        await module.waitUntilIdle()

        #expect(module.rows(query: "libe", filter: .all).isEmpty)
        withExtendedLifetime(brew) {}
    }

    // MARK: Uninstalling

    /// Before asking, the plan names the installed packages that need the selection.
    @Test func thePlanNamesThePackagesThatNeedTheSelection() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        module.prepareUninstall(["formula:libuv", "formula:jq"])
        await module.waitUntilIdle()

        let plan = try #require(module.uninstallPlan)
        #expect(plan.needed.map(\.package.name) == ["libuv"])
        #expect(plan.safe.map(\.package.name) == ["jq"])
        #expect(plan.dependents["formula:libuv"] == ["node"])
        // Nothing removed yet: only reads so far.
        #expect(!brew.calls.contains { $0.hasPrefix("uninstall") })
        withExtendedLifetime(brew) {}
    }

    /// "Keep libuv": only the packages nothing needs are removed, and brew's own safety
    /// check stays on.
    @Test func keepingTheNeededPackageRemovesOnlyTheOthers() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:libuv", "formula:jq"])
        await module.waitUntilIdle()

        module.confirmUninstall(includingNeeded: false)
        await module.waitUntilIdle()

        #expect(brew.calls.filter { $0.hasPrefix("uninstall") } == ["uninstall --formula jq"])
        #expect(module.uninstallPlan == nil)
        withExtendedLifetime(brew) {}
    }

    /// "Uninstall All": the user saw what could break and chose to go on.
    @Test func uninstallingAllOverridesTheDependencyCheck() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:libuv", "formula:jq"])
        await module.waitUntilIdle()

        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(
            brew.calls.filter { $0.hasPrefix("uninstall") }
                == ["uninstall --formula jq libuv --ignore-dependencies"])
        withExtendedLifetime(brew) {}
    }

    /// A package needed only by another selected package is not at risk: both go.
    @Test func aDependentInTheSelectionDoesNotCount() {
        let libuv = Self.package("libuv")
        let node = Self.package("node")
        let plan = UninstallPlan(
            items: [.init(package: libuv, size: 10), .init(package: node, size: 20)],
            dependents: [libuv.id: ["node"]])

        #expect(plan.needed.isEmpty)
        #expect(plan.totalSize == 30)
    }

    /// The space freed is announced only when every package could be measured.
    @Test func theTotalSizeIsUnknownIfOneSizeIs() {
        let plan = UninstallPlan(
            items: [.init(package: Self.package("a"), size: 10), .init(package: Self.package("b"), size: nil)],
            dependents: [:])

        #expect(plan.totalSize == nil)
    }

    // MARK: Cleaning up

    /// One "Clean Up": old versions and cache, then the unused dependencies the analysis listed.
    @Test func cleanupAlsoRemovesTheUnusedDependenciesItListed() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        try #require(module.autoremovePreview == ["c-ares"])

        module.cleanup()
        await module.waitUntilIdle()

        let cleanup = try #require(brew.calls.firstIndex(of: "cleanup"))
        let autoremove = try #require(brew.calls.firstIndex(of: "autoremove"))
        #expect(cleanup < autoremove)
        withExtendedLifetime(brew) {}
    }

    private static func package(_ name: String) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: nil, isOutdated: false, isPinned: false, installedOnRequest: true, homepage: nil)
    }
}
