// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Searching brew from the module: what runs, what is kept, what is shown once.
@MainActor
@Suite("Homebrew search", .serialized, .timeLimit(.minutes(1)))
struct HomebrewSearchTests {

    /// A fresh, empty defaults domain per test, deleted after it.
    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    /// A search lists what is not installed, with details fetched for each kind (one call per
    /// kind); what is installed is already in the list.
    @Test func searchFetchesTheDetailsOfWhatIsNotInstalled() async throws {
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript(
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
            HomebrewModuleTests.brewScript(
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
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript(#"search) if [ "$2" = --formula ]; then echo "$3"; fi ;;"#))
        let module = makeModule(brew)
        module.search("wget")
        await module.waitUntilIdle()
        try #require(module.searchResults != nil)

        module.search("w")
        await module.waitUntilIdle()

        #expect(module.searchResults == nil)
        // Only the valid query ran: by name and by description, for each kind.
        #expect(brew.calls.filter { $0.hasPrefix("search") }.count == 4)
        withExtendedLifetime(brew) {}
    }

    /// A search runs both of brew's searches, and brew writes a tap's formula with its tap in the
    /// name search but by its short name in the description search: one package, listed once.
    @Test func aPackageBothSearchesFindIsListedOnce() async throws {
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript(
                #"""
                search) case "$2 $3" in
                  "--formula pdf") echo 'user/tap/pdftool' ;;
                  "--desc --formula") printf '==> Formulae\npdftool: PDF tool\n' ;;
                  esac ;;
                """#,
                before: #"""
                    if [ "$1" = info ] && [ "$3" = --formula ]; then
                      shift 3
                      printf '{"formulae": ['
                      sep=''
                      for name in "$@"; do
                        printf '%s{"name": "pdftool", "full_name": "user/tap/pdftool", "desc": "PDF tool",
                          "homepage": null, "versions": {"stable": "1"}, "installed": []}' "$sep"
                        sep=','
                      done
                      echo '], "casks": []}'; exit 0
                    fi
                    """#))
        let module = makeModule(brew)

        module.search("pdf")
        await module.waitUntilIdle()

        #expect(module.searchResults?.packages.map(\.name) == ["user/tap/pdftool"])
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

    // MARK: What brew found stays in the list

    /// A formula record for `info`, installed or not.
    static func formula(_ name: String, installed: Bool) -> String {
        let versions = installed ? #"[{"version": "1", "installed_on_request": true}]"# : "[]"
        return #"{"name": "\#(name)", "full_name": "\#(name)", "desc": "Async I/O lib", "homepage": null, "#
            + #""versions": {"stable": "1"}, "installed": \#(versions), "outdated": false, "pinned": false}"#
    }

    /// Installed from the results of a description search: the row stays, now installed. Its
    /// description does not contain "async io" as typed, and brew found it when it was not
    /// installed yet.
    @Test func aResultInstalledFromTheListStaysInIt() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        defer { try? FileManager.default.removeItem(at: flag) }
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(flag.path)' ]
              then echo '{"formulae": [\#(Self.formula("foo", installed: true))], "casks": []}'
              else echo '{"formulae": [], "casks": []}'; fi ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(Self.formula("foo", installed: false))], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --desc --formula") printf '==> Formulae\nfoo: Async I/O lib\n' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        module.search("async io")
        await module.waitUntilIdle()
        try #require(module.rows(query: "async io", filter: .all).map(\.state) == [.notInstalled])

        try Data().write(to: flag)
        module.reload()
        await module.waitUntilIdle()

        let rows = module.rows(query: "async io", filter: .all)
        #expect(rows.map(\.package.name) == ["foo"])
        #expect(rows.map(\.state) == [.installed])
        withExtendedLifetime(brew) {}
    }

    /// brew's name search lists aliases ("python3"); `brew info` answers with the formula
    /// itself ("python@3.15"). Installed, it shows, although neither name holds the other.
    @Test func anInstalledFormulaFoundByItsAliasShows() async throws {
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed"|"info --json=v2 --formula")
              echo '{"formulae": [\#(Self.formula("python@3.15", installed: true))], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --formula python3") echo 'python3' ;;
            esac
            """#)
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()

        module.search("python3")
        await module.waitUntilIdle()

        #expect(module.rows(query: "python3", filter: .all).map(\.package.name) == ["python@3.15"])
        withExtendedLifetime(brew) {}
    }

    /// A common word matches more names than the list shows ("pdf": 38 formulae, 30 casks on
    /// Homebrew 7.0.20). What only the descriptions find still gets its share, or the names
    /// would crowd it out.
    @Test func descriptionMatchesKeepTheirShare() async throws {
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
            "search --formula pdf") printf '\#(names.joined(separator: "\\n"))\n' ;;
            "search --desc --formula") printf '==> Formulae\nname1: x\nbriss: Crop PDF files\n' ;;
            esac
            """#)
        let module = makeModule(brew)

        module.search("pdf")
        await module.waitUntilIdle()

        let found = try #require(module.searchResults?.packages.map(\.name))
        #expect(found.contains("briss"))
        #expect(found.filter { $0.hasPrefix("name") }.count == HomebrewModule.searchDetailLimit)
        withExtendedLifetime(brew) {}
    }
}
