// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The search on screen while things change: a command ends, the user types again, Show More.
@MainActor
@Suite("Homebrew search over time", .serialized, .timeLimit(.minutes(1)))
struct HomebrewSearchChangesTests {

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

    // MARK: A search shown while packages change

    /// foo is installed while the flag file exists (pinned if `pinned`); `brew uninstall`
    /// removes it, as brew would.
    private static func changingScript(flag: URL, pinned: Bool = false) -> String {
        let installed = formula("foo", installed: true).replacing(#""pinned": false"#, with: #""pinned": \#(pinned)"#)
        return #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(flag.path)' ]
              then echo '{"formulae": [\#(installed)], "casks": []}'
              else echo '{"formulae": [], "casks": []}'; fi ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(formula("foo", installed: false))], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --formula foo") echo 'foo' ;;
            "uninstall --formula foo") rm -f '\#(flag.path)' ;;
            esac
            """#
    }

    /// Uninstalled while a search shows it (here in Terminal, so only a reload follows): the row
    /// stays, now to install, even before the search runs again. Otherwise it vanishes, and the
    /// selection and the details with it. No longer installed, it no longer shows its pin.
    @Test func aPackageUninstalledDuringASearchStaysToInstall() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.changingScript(flag: flag, pinned: true))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        module.search("foo")
        await module.waitUntilIdle()
        try #require(module.rows(query: "foo", filter: .all).map(\.state) == [.installed])

        try FileManager.default.removeItem(at: flag)
        module.reload()
        await module.waitUntilIdle()

        let rows = module.rows(query: "foo", filter: .all)
        #expect(rows.map(\.state) == [.notInstalled])
        #expect(rows.first?.package.isPinned == false)
        withExtendedLifetime(brew) {}
    }

    /// A command that installs or removes packages runs the search shown again, so its results
    /// say what is installed now. The names brew found stay the same: only their details are
    /// read again, not brew's search.
    @Test func uninstallingRunsTheSearchShownAgain() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.changingScript(flag: flag))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        module.search("foo")
        await module.waitUntilIdle()

        module.prepareUninstall(["formula:foo"])
        await module.waitUntilIdle()
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(brew.calls.filter { $0 == "search --formula foo" }.count == 1)
        #expect(brew.calls.filter { $0 == "info --json=v2 --formula foo" }.count == 1)
        let rows = module.rows(query: "foo", filter: .all)
        #expect(rows.map(\.state) == [.notInstalled])
        #expect(module.searchResults?.packages.map(\.name) == ["foo"])
        withExtendedLifetime(brew) {}
    }

    // MARK: Show More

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

    // MARK: A command finishing while the user searches

    /// foo installed while the flag exists; "bar" searches until the gate file is gone.
    private static func slowScript(flag: URL, gate: URL? = nil) -> String {
        #"""
        case "$1 $2 $3" in
        "info --json=v2 --installed")
          if [ -e '\#(flag.path)' ]
          then echo '{"formulae": [\#(formula("foo", installed: true))], "casks": []}'
          else echo '{"formulae": [], "casks": []}'; fi ;;
        "info --json=v2 --formula")
          shift 3; printf '{"formulae": ['; sep=''
          for n in "$@"; do
            printf '%s{"name": "%s", "full_name": "%s", "versions": {"stable": "1"}, "installed": []}' "$sep" "$n" "$n"
            sep=','
          done
          echo '], "casks": []}' ;;
        "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
        "search --formula foo") echo 'foo' ;;
        "search --formula bar") while [ -e '\#(gate?.path ?? "")' ]; do sleep 0.05; done; echo 'bar' ;;
        "uninstall --formula foo") rm -f '\#(flag.path)' ;;
        esac
        """#
    }

    /// The user types "bar" while an uninstall runs: when it ends, the search asked for ("bar")
    /// runs again, not the one shown before ("foo"). Otherwise the field says "bar" and the list
    /// shows nothing until the user types again.
    @Test func aCommandEndingDoesNotReplaceANewerSearch() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-gate-\(UUID())")
        try Data().write(to: flag)
        try Data().write(to: gate)
        defer {
            try? FileManager.default.removeItem(at: flag)
            try? FileManager.default.removeItem(at: gate)
        }
        let brew = try FakeBrew(Self.slowScript(flag: flag, gate: gate))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        module.search("foo")
        await module.waitUntilIdle()
        module.prepareUninstall(["formula:foo"])
        await module.waitUntilIdle()

        // "bar" is still searching when the uninstall ends: the gate holds it until the search
        // that follows the uninstall has started.
        module.search("bar")
        try #require(try await waitUntil { brew.calls.contains("search --formula bar") })
        module.confirmUninstall(includingNeeded: true)
        try #require(
            try await waitUntil {
                brew.calls.filter { $0 == "search --formula bar" }.count == 2
                    || brew.calls.contains("info --json=v2 --formula foo")
            })
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.searchResults?.query == "bar")
        #expect(module.rows(query: "bar", filter: .all).map(\.package.name) == ["bar"])
        withExtendedLifetime(brew) {}
    }

    /// Search field emptied: no search is on screen, a command runs none again (it would keep
    /// the buttons disabled for nothing).
    @Test func aClearedSearchDoesNotRunAgain() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.slowScript(flag: flag))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        module.search("foo")
        await module.waitUntilIdle()
        module.clearSearch()
        module.prepareUninstall(["formula:foo"])
        await module.waitUntilIdle()
        let before = brew.calls.count

        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(module.searchResults == nil)
        #expect(
            !brew.calls.dropFirst(before).contains {
                $0.hasPrefix("search") || $0.hasPrefix("info --json=v2 --formula")
            })
        withExtendedLifetime(brew) {}
    }

    /// A new catalogue may find other packages: after `brew update`, brew searches again.
    @Test func updatingHomebrewSearchesBrewAgain() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.slowScript(flag: flag))
        let module = makeModule(brew)
        module.search("foo")
        await module.waitUntilIdle()

        module.updateHomebrew()
        await module.waitUntilIdle()

        #expect(brew.calls.filter { $0 == "search --formula foo" }.count == 2)
        #expect(module.searchResults?.query == "foo")
        withExtendedLifetime(brew) {}
    }

    /// A search replaced by a newer one stops: the spinner (and Show More's) stays until the
    /// newer one ends.
    @Test func searchingLastsUntilTheNewestSearchEnds() async throws {
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "search --formula aa") sleep 1; echo aa ;;
            "search --formula bb") sleep 1; echo bb ;;
            "info --json=v2 --formula") echo '{"formulae": [], "casks": []}' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.search("aa")
        try #require(try await waitUntil { brew.calls.contains("search --formula aa") })
        module.search("bb")
        try #require(try await waitUntil { brew.calls.contains("search --formula bb") })

        let stopped = try await waitUntil(attempts: 30) { !module.isSearching }

        #expect(!stopped)
        await module.waitUntilIdle()
        #expect(!module.isSearching)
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

    /// Show More belongs to the search shown: while a newer one runs, it does nothing (the
    /// button is disabled then, this is the module's own guard).
    @Test func showMoreWaitsForTheSearchAskedFor() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-gate-\(UUID())")
        try Data().write(to: gate)
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.slowScript(flag: flag, gate: gate))
        let module = makeModule(brew)
        module.search("foo")
        await module.waitUntilIdle()

        module.search("bar")
        try #require(try await waitUntil { brew.calls.contains("search --formula bar") })
        module.showMoreResults()
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.searchResults?.query == "bar")
        #expect(module.searchResults?.packages.map(\.name) == ["bar"])
        withExtendedLifetime(brew) {}
    }

    /// Turning the module off while the lists are read again after a command: the search shown
    /// is not run again. A module that is off runs no brew command.
    @Test func turningTheModuleOffDuringTheReloadRunsNoSearch() async throws {
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-gate-\(UUID())")
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(gate.path)' ]; then sleep 30; fi
              echo '{"formulae": [], "casks": []}' ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(Self.formula("bar", installed: false))], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --formula bar") echo 'bar' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.search("bar")
        await module.waitUntilIdle()
        try #require(brew.calls.filter { $0 == "info --json=v2 --formula bar" }.count == 1)

        try Data().write(to: gate)
        module.upgrade([BrewPackageRef(name: "bar", kind: .formula)])
        // The reload after the upgrade is reading the installed packages: stop lands there.
        try #require(try await waitUntil { brew.calls.contains("info --json=v2 --installed") })
        let callsAtStop = brew.calls.count
        module.stop()
        await module.waitUntilIdle()

        #expect(!brew.calls[callsAtStop...].contains("info --json=v2 --formula bar"))
        withExtendedLifetime(brew) {}
    }
}
