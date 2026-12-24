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
        search) case "$2" in
          --formula) if [ "$3" = lib ]; then printf 'libuv\nlibev\n'; fi ;;
          --desc) if [ "$3" = --formula ]; then printf '==> Formulae\nlibuv: Async I/O\n'; fi ;;
          esac ;;
        uses) if [ "$3 $4" = "--formula libuv" ]; then echo 'node'; fi ;;
        autoremove) if [ "$2" = --dry-run ]; then printf '==> Would autoremove 1 unneeded formula:\nc-ares\n'; fi ;;
        esac
        """#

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

    // MARK: Search

    /// Installed packages are filtered on the spot by name and by description: jq's description
    /// says "JSON", its name does not.
    @Test func installedPackagesMatchByNameOrDescription() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        #expect(module.rows(query: "json", filter: .all).map(\.package.name) == ["jq"])
        #expect(module.rows(query: "jq", filter: .all).map(\.package.name) == ["jq"])
        withExtendedLifetime(brew) {}
    }

    /// brew ignores spaces and most punctuation ("async io" finds "Async I/O"): an installed
    /// package brew finds shows even when the text match on the spot misses it. Before, it was
    /// left out of the installed rows and dropped from the results as installed: not shown at all.
    @Test func anInstalledPackageBrewFindsShowsEvenWhenTheTextDiffers() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        module.search("async io")
        await module.waitUntilIdle()

        #expect(module.rows(query: "async io", filter: .all).map(\.package.name) == ["libuv"])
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
        #expect(plan.dependents["formula:libuv"] == [.formula("node")])
        #expect(plan.unchecked.isEmpty)
        #expect(plan.checkedSafe.map(\.package.name) == ["jq"])
        #expect(plan.safetyClaim == .allChecked)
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
                == ["uninstall --formula libuv --ignore-dependencies", "uninstall --formula jq"])
        withExtendedLifetime(brew) {}
    }

    /// "Uninstall All" forces only the packages the user saw at risk. One whose check failed
    /// was shown as safe: it goes without the override, so brew still refuses it if others
    /// need it.
    @Test func uninstallingAllNeverForcesAnUncheckedPackage() async throws {
        let script = Self.script.replacingOccurrences(
            of: "uses) if [ \"$3 $4\" = \"--formula libuv\" ]; then echo 'node'; fi ;;",
            with:
                "uses) if [ \"$3 $4\" = \"--formula libuv\" ]; then echo 'node'; "
                + "elif [ \"$4\" = wget ]; then exit 1; fi ;;"
        )
        #expect(script != Self.script)
        let brew = try FakeBrew(script)
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:libuv", "formula:wget"])
        await module.waitUntilIdle()
        #expect(module.uninstallPlan?.safe.map(\.package.name) == ["wget"])
        // The confirmation says the check failed, rather than "nothing else needs it".
        #expect(module.uninstallPlan?.unchecked.map(\.package.name) == ["wget"])
        #expect(module.uninstallPlan?.checkedSafe.isEmpty == true)
        #expect(module.uninstallPlan?.safetyClaim == .noneChecked)

        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(
            brew.calls.filter { $0.hasPrefix("uninstall") }
                == ["uninstall --formula libuv --ignore-dependencies", "uninstall --formula wget"])
        withExtendedLifetime(brew) {}
    }

    /// A package needed only by another selected package is not at risk: both go.
    @Test func aDependentInTheSelectionDoesNotCount() {
        let libuv = Self.package("libuv")
        let node = Self.package("node")
        let plan = UninstallPlan(
            items: [.init(package: libuv, size: 10), .init(package: node, size: 20)],
            dependents: [libuv.id: [.formula("node")]])

        #expect(plan.needed.isEmpty)
        #expect(plan.totalSize == 30)
    }

    /// brew prints a tap's formula by its full name, as the selection has it: the package it needs is
    /// not reported at risk.
    @Test func aTapFormulaInTheSelectionDoesNotCount() {
        let lib = Self.package("lib")
        let tool = BrewPackage(
            kind: .formula, name: "me/tap/tool", displayName: "tool", summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
        let plan = UninstallPlan(
            items: [.init(package: lib, size: 10), .init(package: tool, size: 20)],
            dependents: [lib.id: [.formula("me/tap/tool")]])

        #expect(plan.needed.isEmpty)
    }

    /// Casks go first: brew counts a cask still installed as a dependent of a formula, even
    /// one the same selection removes, and no formula can need a cask.
    @Test func uninstallingRemovesTheCasksBeforeTheFormulae() throws {
        let needed = Self.package("libuv")
        let safe = Self.package("jq")
        let cask = BrewPackage(
            kind: .cask, name: "app", displayName: "App", summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
        let plan = UninstallPlan(
            items: [needed, safe, cask].map { .init(package: $0, size: nil) },
            dependents: [needed.id: [.formula("node")]])

        #expect(
            try plan.writes(includingNeeded: true).map(\.arguments) == [
                ["uninstall", "--cask", "app"],
                ["uninstall", "--formula", "libuv", "--ignore-dependencies"],
                ["uninstall", "--formula", "jq"],
            ])
        #expect(
            try plan.writes(includingNeeded: false).map(\.arguments) == [
                ["uninstall", "--cask", "app"], ["uninstall", "--formula", "jq"],
            ])
    }

    /// The space freed is announced only when every package could be measured.
    @Test func theTotalSizeIsUnknownIfOneSizeIs() {
        let plan = UninstallPlan(
            items: [.init(package: Self.package("a"), size: 10), .init(package: Self.package("b"), size: nil)],
            dependents: [:])

        #expect(plan.totalSize == nil)
    }

    // MARK: Cleaning up

    /// One "Clean Up": old versions and cache, then the unused dependencies the analysis listed,
    /// by name, not whatever `brew autoremove` would find by then.
    @Test func cleanupAlsoRemovesTheUnusedDependenciesItListed() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        try #require(module.autoremovePreview == ["c-ares"])

        module.cleanup(pruneAllCache: false)
        await module.waitUntilIdle()

        let cleanup = try #require(brew.calls.firstIndex(of: "cleanup"))
        let uninstall = try #require(brew.calls.firstIndex(of: "uninstall --formula c-ares"))
        #expect(cleanup < uninstall)
        #expect(!brew.calls.contains("autoremove"))
        withExtendedLifetime(brew) {}
    }

    // MARK: Pinning

    /// wget is pinned and has an update, jq is pinned without one, libuv is not pinned.
    private static let pinnedScript = #"""
        case "$1" in
        --version) echo 'Homebrew 4.6.0' ;;
        info) echo '{"formulae": [
          {"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null, "versions": {"stable": "1.25"},
           "installed": [{"version": "1.24", "installed_on_request": true}], "outdated": true, "pinned": true},
          {"name": "jq", "full_name": "jq", "desc": "JSON processor", "homepage": null, "versions": {"stable": "1.8"},
           "installed": [{"version": "1.8", "installed_on_request": true}], "outdated": false, "pinned": true},
          {"name": "libuv", "full_name": "libuv", "desc": "Async I/O", "homepage": null, "versions": {"stable": "1.5"},
           "installed": [{"version": "1.5", "installed_on_request": false}], "outdated": false, "pinned": false}],
          "casks": []}' ;;
        outdated) echo '{"formulae": [{"name": "wget", "installed_versions": ["1.24"],
          "current_version": "1.25", "pinned": true}], "casks": []}' ;;
        esac
        """#

    /// brew skips a pinned package: it is not an update, but the version it skips stays known,
    /// for the details to say what the pin holds back.
    @Test func aPinnedPackageKeepsTheVersionItSkips() async throws {
        let brew = try FakeBrew(Self.pinnedScript)
        let module = await loadedModule(brew)

        let wget = try #require(module.row(id: "formula:wget"))
        #expect(wget.state == .installed)
        #expect(wget.newVersion == nil)
        #expect(wget.skippedVersion == "1.25")
        #expect(module.row(id: "formula:jq")?.skippedVersion == nil)
        #expect(module.rows(query: "", filter: .updates).isEmpty)
        withExtendedLifetime(brew) {}
    }

    /// A mixed selection offers both: Pin for the packages that are not pinned, Unpin for those
    /// that are. A package that is not installed cannot be pinned.
    @Test func pinAndUnpinEachCountTheirOwnPackages() async throws {
        let brew = try FakeBrew(Self.pinnedScript)
        let module = await loadedModule(brew)
        let installed = module.rows(query: "", filter: .all)
        let notInstalled = HomebrewRow(
            package: Self.package("libev"), state: .notInstalled, version: "4.33", newVersion: nil,
            skippedVersion: nil)

        let rows = installed + [notInstalled]

        #expect(rows.toPin.map(\.package.name) == ["libuv"])
        #expect(Set(rows.toUnpin.map(\.package.name)) == ["wget", "jq"])
        withExtendedLifetime(brew) {}
    }

    /// brew refuses to uninstall a pinned package, and still exits with 0 ("wget is pinned. You
    /// must unpin it to uninstall."): uninstalling unpins it first, as the confirmation says.
    @Test func uninstallingAPinnedPackageUnpinsItFirst() async throws {
        let brew = try FakeBrew(Self.pinnedScript)
        let module = await loadedModule(brew)

        module.prepareUninstall(["formula:wget", "formula:libuv"])
        await module.waitUntilIdle()
        #expect(module.uninstallPlan?.pinned.map(\.package.name) == ["wget"])
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        let unpin = try #require(brew.calls.firstIndex(of: "unpin --formula wget"))
        let uninstall = try #require(brew.calls.firstIndex { $0.hasPrefix("uninstall --formula") })
        #expect(unpin < uninstall)
        #expect(!brew.calls.contains("unpin --formula libuv"))
        withExtendedLifetime(brew) {}
    }

    /// In the Updates filter, a selected package that stops being an update (pinned, upgraded)
    /// stays in view while it is selected, so its details do not vanish under the user.
    @Test func theUpdatesFilterKeepsTheRowsItIsAskedToKeep() async throws {
        let brew = try FakeBrew(Self.pinnedScript)
        let module = await loadedModule(brew)

        #expect(module.rows(query: "", filter: .updates).isEmpty)
        let kept = module.rows(query: "", filter: .updates, keeping: ["formula:wget"])
        #expect(kept.map(\.package.name) == ["wget"])
        // Only an installed package can be kept: an uninstalled one leaves the list.
        #expect(module.keptInView(["formula:wget", "formula:gone"], shown: []) == ["formula:wget"])
        #expect(module.keptInView(["formula:wget"], shown: ["formula:wget"]).isEmpty)
        withExtendedLifetime(brew) {}
    }

    /// brew takes one kind per command: formulae and casks pinned together make two calls.
    @Test func pinningFormulaeAndCasksRunsOneCommandPerKind() async throws {
        let brew = try FakeBrew(Self.pinnedScript)
        let module = await loadedModule(brew)

        module.pin([
            BrewPackageRef(name: "libuv", kind: .formula), BrewPackageRef(name: "firefox", kind: .cask),
        ])
        await module.waitUntilIdle()

        #expect(brew.calls.contains("pin --formula libuv"))
        #expect(brew.calls.contains("pin --cask firefox"))
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// When some checks failed, only the packages that were checked are called safe.
    @Test func onlyCheckedPackagesAreCalledSafe() {
        let jq = UninstallPlan.Item(package: Self.package("jq"), size: nil)
        let wget = UninstallPlan.Item(package: Self.package("wget"), size: nil)
        let plan = UninstallPlan(items: [jq, wget], dependents: [:], unchecked: [wget.id])
        #expect(plan.safetyClaim == .someChecked)
        #expect(plan.checkedSafe.map(\.package.name) == ["jq"])
        #expect(plan.unchecked.map(\.package.name) == ["wget"])
    }

    /// ↓ goes from the Homebrew line to Sources, then to the first package, and ↑ comes back;
    /// anywhere else the list moves by itself.
    @Test func theArrowKeysCrossTheFixedLines() {
        let first = Self.package("a").id
        let second = Self.package("b").id

        #expect(HomebrewItem.lineBelow([.overview], firstShown: first) == .sources)
        #expect(HomebrewItem.lineBelow([.sources], firstShown: first) == .package(first))
        #expect(HomebrewItem.lineAbove([.package(first)], firstShown: first) == .sources)
        #expect(HomebrewItem.lineAbove([.sources], firstShown: first) == .overview)

        // No package shown.
        #expect(HomebrewItem.lineBelow([.overview], firstShown: nil) == .sources)
        #expect(HomebrewItem.lineBelow([.sources], firstShown: nil) == nil)
        #expect(HomebrewItem.lineAbove([.sources], firstShown: nil) == .overview)

        #expect(HomebrewItem.lineAbove([.package(second)], firstShown: first) == nil)
        #expect(HomebrewItem.lineAbove([.package(first), .package(second)], firstShown: first) == nil)
        #expect(HomebrewItem.lineAbove([.overview], firstShown: first) == nil)
        #expect(HomebrewItem.lineBelow([.package(first)], firstShown: first) == nil)
    }

    private static func package(_ name: String) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
    }
}
