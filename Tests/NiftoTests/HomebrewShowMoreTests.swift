// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Long search results: 25 names per search and per kind, then "25 of 30" and Show More.
@MainActor
@Suite("Homebrew search Show More", .serialized, .timeLimit(.minutes(1)))
struct HomebrewShowMoreTests {

    /// A fresh, empty defaults domain per test, deleted after it.
    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    private static func formula(_ name: String, installed: Bool) -> String {
        HomebrewSearchTests.formula(name, installed: installed)
    }

    /// 30 names found: 25 show, the count says so, and Show More brings the rest without
    /// searching brew again (only their details are fetched). HIG Search fields: "Provide the
    /// most relevant search results first"; Notes ends a cut section with "Show More".
    @Test func showMoreBringsTheRestOfTheResults() async throws {
        let names = (1...30).map { "name\($0)" }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --formula")
              shift 3; printf '{"formulae": ['; sep=''
              for n in "$@"; do
                printf '%s{"name": "%s", "full_name": "%s",' "$sep" "$n" "$n"
                printf ' "versions": {"stable": "1"}, "installed": []}'
                sep=','
              done
              echo '], "casks": []}' ;;
            "search --formula name") printf '\#(names.joined(separator: "\\n"))\n' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.search("name")
        await module.waitUntilIdle()

        #expect(module.searchResults?.packages.count == 25)
        #expect(module.moreResults(query: "name") == .init(shown: 25, found: 30))

        module.showMoreResults()
        await module.waitUntilIdle()

        #expect(module.searchResults?.packages.count == 30)
        #expect(module.moreResults(query: "name") == nil)
        // By name and by description, for each kind: all from the first search.
        #expect(brew.calls.filter { $0.hasPrefix("search") }.count == 4)
        withExtendedLifetime(brew) {}
    }

    /// Installed packages brew finds are already in the list above the results: "25 of 30"
    /// counts only the others (32 found, 2 installed).
    @Test func showMoreCountsOnlyPackagesNotInstalled() async throws {
        let names = (1...32).map { "name\($0)" }
        let installed = ["name1", "name2"].map { Self.formula($0, installed: true) }.joined(separator: ", ")
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed") echo '{"formulae": [\#(installed)], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "info --json=v2 --formula")
              shift 3; printf '{"formulae": ['; sep=''
              for n in "$@"; do
                printf '%s{"name": "%s", "full_name": "%s",' "$sep" "$n" "$n"
                printf ' "versions": {"stable": "1"}, "installed": []}'
                sep=','
              done
              echo '], "casks": []}' ;;
            "search --formula name") printf '\#(names.joined(separator: "\\n"))\n' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        try #require(module.installed.count == 2)
        module.search("name")
        await module.waitUntilIdle()

        #expect(module.moreResults(query: "name") == .init(shown: 25, found: 30))
        withExtendedLifetime(brew) {}
    }

    /// Show More belongs to the results on screen: for another query, there is none.
    @Test func showMoreIsOnlyForTheResultsShown() async throws {
        let names = (1...30).map { "name\($0)" }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "search --formula name") printf '\#(names.joined(separator: "\\n"))\n' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.search("name")
        await module.waitUntilIdle()

        #expect(module.moreResults(query: "name") != nil)
        #expect(module.moreResults(query: "nam") == nil)
        withExtendedLifetime(brew) {}
    }

    /// A tap's formula that brew's two searches write differently counts once: 30 packages,
    /// not 60.
    @Test func showMoreCountsEachPackageOnce() async throws {
        let full = (1...30).map { "me/tap/nx\($0)" }
        let short = (1...30).map { "nx\($0)" }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --formula")
              shift 3; printf '{"formulae": ['; sep=''
              for n in "$@"; do s="${n##*/}"
                printf '%s{"name": "%s", "full_name": "me/tap/%s",' "$sep" "$s" "$s"
                printf ' "versions": {"stable": "1"}, "installed": []}'
                sep=','
              done
              echo '], "casks": []}' ;;
            "search --formula nx") printf '\#(full.joined(separator: "\\n"))\n' ;;
            "search --desc --formula") printf '\#(short.map { "\($0): d" }.joined(separator: "\\n"))\n' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.search("nx")
        await module.waitUntilIdle()

        #expect(module.rows(query: "nx", filter: .all).count == 25)
        #expect(module.moreResults(query: "nx") == .init(shown: 25, found: 30))
        withExtendedLifetime(brew) {}
    }
}
