// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Homebrew search over time", .serialized, .timeLimit(.minutes(1)))
struct HomebrewSearchChangesTests {

    // MARK: A search shown while packages change

    /// foo is installed while the flag file exists (pinned if `pinned`); `brew uninstall`
    /// removes it, as brew would.
    private static func changingScript(flag: URL, pinned: Bool = false) -> String {
        let installed = BrewScript.formula("foo", installed: true).replacing(
            #""pinned": false"#, with: #""pinned": \#(pinned)"#)
        let notInstalled = BrewScript.formula("foo", installed: false)
        return #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(flag.path)' ]
              then echo '{"formulae": [\#(installed)], "casks": []}'
              else echo '{"formulae": [], "casks": []}'; fi ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(notInstalled)], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --formula foo") echo 'foo' ;;
            "uninstall --formula foo") rm -f '\#(flag.path)' ;;
            esac
            """#
    }

    @Test func aPackageUninstalledDuringASearchStaysToInstall() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.changingScript(flag: flag, pinned: true))
        let module = await loadedModule(brew)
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

    @Test func uninstallingRunsTheSearchShownAgain() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.changingScript(flag: flag))
        let module = await loadedModule(brew)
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

    // MARK: A command finishing while the user searches

    /// foo installed while the flag exists; "bar" searches until the gate file is gone.
    private static func slowScript(flag: URL, gate: URL? = nil) -> String {
        #"""
        case "$1 $2 $3" in
        "info --json=v2 --installed")
          if [ -e '\#(flag.path)' ]
          then echo '{"formulae": [\#(BrewScript.formula("foo", installed: true))], "casks": []}'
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
        let module = await loadedModule(brew)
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

    @Test func aClearedSearchDoesNotRunAgain() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        try Data().write(to: flag)
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(Self.slowScript(flag: flag))
        let module = await loadedModule(brew)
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

    @Test func searchingLastsUntilTheNewestSearchEnds() async throws {
        // The newer search lasts until this file goes, however slow the machine is.
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-gate-\(UUID())")
        try Data().write(to: gate)
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "search --formula aa") sleep 1; echo aa ;;
            "search --formula bb") while [ -e '\#(gate.path)' ]; do sleep 0.05; done; echo bb ;;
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
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        #expect(!module.isSearching)
        withExtendedLifetime(brew) {}
    }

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

    @Test func turningTheModuleOffDuringTheReloadRunsNoSearch() async throws {
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-gate-\(UUID())")
        defer { try? FileManager.default.removeItem(at: gate) }
        let bar = BrewScript.formula("bar", installed: false)
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(gate.path)' ]; then sleep 30; fi
              echo '{"formulae": [], "casks": []}' ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(bar)], "casks": []}' ;;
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
