// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Homebrew search Show More", .serialized, .timeLimit(.minutes(1)))
struct HomebrewShowMoreTests {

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

    @Test func showMoreCountsOnlyPackagesNotInstalled() async throws {
        let names = (1...32).map { "name\($0)" }
        let installed = ["name1", "name2"].map { BrewScript.formula($0, installed: true) }.joined(separator: ", ")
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
        let module = await loadedModule(brew)
        try #require(module.installed.count == 2)
        module.search("name")
        await module.waitUntilIdle()

        #expect(module.moreResults(query: "name") == .init(shown: 25, found: 30))
        withExtendedLifetime(brew) {}
    }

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
