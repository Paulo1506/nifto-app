// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// What the details column shows: the selected package, whatever the list shows, the
/// installed packages its dependencies name, and Homebrew's overview when no package is selected.
@MainActor
@Suite("Homebrew details", .serialized, .timeLimit(.minutes(1)))
struct HomebrewDetailsTests {

    /// wget and node have an update; wget needs libidn2, installed from a tap; searching "lib"
    /// finds libev.
    private static let script = #"""
        if [ "$1" = info ] && [ "$3" = --formula ]; then
          echo '{"formulae": [{"name": "libev", "full_name": "libev", "desc": "Event loop", "homepage": null,
            "versions": {"stable": "4.33"}, "installed": []}], "casks": []}'; exit 0
        fi
        case "$1" in
        --version) echo 'Homebrew 4.6.0' ;;
        info) echo '{"formulae": [
          {"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null, "versions": {"stable": "1.25"},
           "installed": [{"version": "1.24", "installed_on_request": true,
             "runtime_dependencies": [{"full_name": "libidn2", "declared_directly": true}]}],
           "outdated": true, "pinned": false},
          {"name": "node", "full_name": "node", "desc": "JavaScript", "homepage": null, "versions": {"stable": "26"},
           "installed": [{"version": "25", "installed_on_request": true}], "outdated": true, "pinned": false},
          {"name": "libidn2", "full_name": "user/tap/libidn2", "desc": "IDN", "homepage": null,
           "versions": {"stable": "2.3"}, "installed": [{"version": "2.3", "installed_on_request": false}],
           "outdated": false, "pinned": false}],
          "casks": []}' ;;
        outdated) echo '{"formulae": [{"name": "wget", "installed_versions": ["1.24"],
          "current_version": "1.25", "pinned": false}, {"name": "node", "installed_versions": ["25"],
          "current_version": "26", "pinned": false}], "casks": []}' ;;
        search) if [ "$2" = --formula ]; then printf 'libev\n'; fi ;;
        esac
        """#

    /// A dependency clicked in the details may be hidden by the search or the Updates filter:
    /// the details still find it, with its state and version.
    @Test func findsTheSelectedRowWhateverTheListShows() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        #expect(
            !module.rows(query: "wget", filter: .updates).contains {
                $0.package.name == "user/tap/libidn2"
            })
        let row = try #require(module.row(id: "formula:user/tap/libidn2"))
        #expect(row.state == .dependency)
        #expect(row.version == "2.3")

        let wget = try #require(module.row(id: "formula:wget"))
        #expect(wget.versionText == "1.24 → 1.25")
        #expect(module.row(id: "formula:nothing") == nil)
        withExtendedLifetime(brew) {}
    }

    /// Search "wget" with the Updates filter, then follow wget's dependency: the search hides
    /// libidn2, so it is cleared and the filter goes back to All, in one change. Clearing only
    /// the search would show node and wget, and the selection of libidn2 would be dropped.
    @Test func theListChangesToShowAPackagePickedInTheDetails() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let libidn2: Set = ["formula:user/tap/libidn2"]

        let shown = try #require(module.listShowing(libidn2, query: "wget", filter: .updates))
        #expect(shown.query.isEmpty)
        #expect(shown.filter == .all)
        #expect(
            module.rows(query: shown.query, filter: shown.filter).contains { libidn2.contains($0.id) })

        // A search that still matches is kept; a package already shown changes nothing.
        #expect(module.listShowing(libidn2, query: "idn", filter: .updates)?.query == "idn")
        #expect(module.listShowing(["formula:wget"], query: "wget", filter: .updates) == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func findsASearchResultThatIsNotInstalled() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        module.search("lib")
        await module.waitUntilIdle()

        let row = try #require(module.row(id: "formula:libev"))
        #expect(row.state == .notInstalled)
        #expect(row.version == "4.33")
        withExtendedLifetime(brew) {}
    }

    /// The Updates filter applies to a search too, which is why the list keeps it in view while
    /// searching: with it on, "lib" shows neither libidn2 (no update) nor libev (not installed).
    @Test func theUpdatesFilterAppliesToASearch() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        module.search("lib")
        await module.waitUntilIdle()

        #expect(module.rows(query: "lib", filter: .updates).isEmpty)
        let all = module.rows(query: "lib", filter: .all).map(\.package.name)
        #expect(all == ["user/tap/libidn2", "libev"])
        withExtendedLifetime(brew) {}
    }

    /// wget's receipt names "libidn2", brew lists it as "user/tap/libidn2": the same package,
    /// so "Depends on" links to it and "Used by" lists wget.
    @Test func matchesDependenciesWrittenWithoutTheirTap() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        #expect(module.dependencyLookup.package(named: "libidn2")?.name == "user/tap/libidn2")
        #expect(module.dependencyLookup.package(named: "openssl@3") == nil)
        #expect(module.dependents["user/tap/libidn2"] == ["wget"])
        withExtendedLifetime(brew) {}
    }

    /// The Homebrew line, or nothing, shows the overview; one package its details; several
    /// packages, in the list's order, what can be done to all of them. A package that is gone
    /// does not count, and the Homebrew line gives way to a package selected with it.
    @Test func showsTheDetailsOfTheSelection() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let wget = try #require(module.row(id: "formula:wget"))
        let node = try #require(module.row(id: "formula:node"))

        #expect(module.detail(for: [.overview]) == .overview)
        #expect(module.detail(for: []) == .overview)
        #expect(module.detail(for: [.package("formula:gone")]) == .overview)
        #expect(module.detail(for: [.overview, .package(wget.id)]) == .package(wget))
        #expect(module.detail(for: [.package(wget.id), .package(node.id)]) == .packages([node, wget]))
        withExtendedLifetime(brew) {}
    }

    /// The Sources line shows the sources, and gives way to a package selected with it.
    @Test func selectingSourcesShowsThem() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let wget = try #require(module.row(id: "formula:wget"))

        #expect(module.detail(for: [.sources]) == .sources)
        #expect(module.detail(for: [.sources, .package(wget.id)]) == .package(wget))
        withExtendedLifetime(brew) {}
    }

    /// A package that leaves the list leaves the selection; when nothing is left, the Homebrew
    /// line is selected again, so the details are never blank.
    @Test func keepsOnlyWhatTheListStillShows() {
        let wget = HomebrewItem.package("formula:wget")
        let node = HomebrewItem.package("formula:node")

        #expect(HomebrewItem.kept([wget, node], shown: ["formula:wget"]) == [wget])
        #expect(HomebrewItem.kept([wget], shown: []) == [.overview])
        #expect(HomebrewItem.kept([.overview], shown: []) == [.overview])
        #expect(HomebrewItem.kept([], shown: ["formula:wget"]) == [.overview])
    }

    /// The Sources line is no package: what the list shows never takes it out of the selection.
    @Test func theSourcesLineStaysSelected() {
        #expect(HomebrewItem.kept([.sources], shown: []) == [.sources])
        #expect(HomebrewItem.kept([.package("formula:gone")], shown: ["formula:wget"]) == [.overview])
    }
}
