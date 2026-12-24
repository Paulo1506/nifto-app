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

    /// A search lists what is not installed, with details fetched for each kind (one call per
    /// kind); what is installed is already in the list.
    @Test func searchFetchesTheDetailsOfWhatIsNotInstalled() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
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
        let module = await loadedModule(brew)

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
            BrewScript.wgetOutdated(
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

    /// A brew that finds `names` and, as the real one, gives no details at all as soon as one of those asked for is
    /// in `refused`, naming the first of them only.
    private func brewRefusing(_ refused: [String], among names: [String], kind: BrewPackageKind) throws -> FakeBrew {
        let formulae =
            #"{"name": "%s", "full_name": "%s", "desc": "Tool", "versions": {"stable": "2"}, "installed": []}"#
        let casks = #"{"token": "%s", "full_token": "%s", "name": [], "desc": "Tool", "version": "2"}"#
        let (record, before, after) =
            switch kind {
            case .formula: (formulae, #"{"formulae": ["#, #"], "casks": []}"#)
            case .cask: (casks, #"{"formulae": [], "casks": ["#, "]}")
            }
        return try FakeBrew(
            BrewScript.wgetOutdated(
                #"""
                search) if [ "$2" = \#(kind.flag) ]; then printf '%s\n' \#(names.joined(separator: " ")); fi ;;
                tap-info) echo '\#(SourcesBrew.tap("acme/x"))' ;;
                trust) echo '\#(SourcesBrew.trust(formulae: ["acme/x/fine"], casks: ["acme/x/fine"]))' ;;
                """#,
                before: #"""
                    if [ "$1" = info ] && [ "$3" = \#(kind.flag) ]; then
                      shift 3
                      for n in "$@"; do case " \#(refused.joined(separator: " ")) " in *" $n "*)
                        echo "Error: Refusing to load \#(kind.rawValue) $n from untrusted tap ${n%/*}." >&2; exit 1 ;;
                      esac; done
                      printf '\#(before)'; sep=''
                      for n in "$@"; do printf "$sep"'\#(record)' "$n" "$n"; sep=', '; done
                      echo '\#(after)'; exit 0
                    fi
                    """#))
    }

    private func detailCalls(_ brew: FakeBrew, _ kind: BrewPackageKind) -> [String] {
        let command = "info --json=v2 \(kind.flag) "
        return brew.calls.filter { $0.hasPrefix(command) }.map { String($0.dropFirst(command.count)) }
    }

    /// The names whose details show, of the results on screen.
    private func described(_ module: HomebrewModule) -> [String]? {
        module.searchResults?.packages.filter { $0.summary != nil }.map(\.name)
    }

    /// One more call for each source refused, not for each package: a source may have many.
    @Test(arguments: BrewPackageKind.allCases)
    func aRefusedResultLeavesTheOthersTheirDetails(_ kind: BrewPackageKind) async throws {
        let names = ["jq", "acme/x/one", "yq", "acme/x/two", "other/y/three"]
        let brew = try brewRefusing(names.filter { $0.contains("/") }, among: names, kind: kind)
        let module = makeModule(brew)

        module.search("tool")
        await module.waitUntilIdle()

        #expect(described(module) == ["jq", "yq"])
        #expect(module.searchResults?.packages.map(\.name).sorted() == names.sorted())
        #expect(
            detailCalls(brew, kind) == [names.joined(separator: " "), "jq yq other/y/three", "jq yq"])
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// brew trusts one package of the source by itself: it keeps its details.
    @Test func aTrustedPackageOfARefusedSourceKeepsItsDetails() async throws {
        let refused = ["acme/x/one", "acme/x/two"]
        let brew = try brewRefusing(refused, among: ["jq", "acme/x/fine"] + refused, kind: .formula)
        let module = makeModule(brew)
        module.readSources()
        await module.waitUntilIdle()

        module.search("tool")
        await module.waitUntilIdle()

        #expect(described(module) == ["acme/x/fine", "jq"])
        #expect(module.searchResults?.packages.count == 4)
        #expect(detailCalls(brew, .formula).count == 2)
        withExtendedLifetime(brew) {}
    }

    /// The trust list read earlier can be out of date: what brew refuses is left out all the same.
    @Test func aPackageNoLongerTrustedIsLeftOut() async throws {
        let brew = try brewRefusing(["acme/x/fine"], among: ["jq", "acme/x/fine"], kind: .formula)
        let module = makeModule(brew)
        module.readSources()
        await module.waitUntilIdle()

        try #require(module.taps.sources?.trust?.formulae == ["acme/x/fine"])

        module.search("tool")
        await module.waitUntilIdle()

        #expect(described(module) == ["jq"])
        withExtendedLifetime(brew) {}
    }

    /// brew's refusal gives the full current name. The search may have found the short one, or a former one
    /// ("sentry-cli", now "getsentry/tools/sentry"), which the trust list may still name.
    @Test(arguments: ["thing", "old-thing", "acme/x/old-thing"])
    func aResultRefusedUnderAnotherNameIsLeftOut(_ found: String) async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                #"""
                search) if [ "$2" = --formula ]; then printf '%s\n' jq \#(found) yq entr; fi ;;
                tap-info) echo '\#(SourcesBrew.tap("acme/x"))' ;;
                trust) echo '\#(SourcesBrew.trust(formulae: ["acme/x/old-thing"]))' ;;
                """#,
                before: #"""
                    if [ "$1" = info ] && [ "$3" = --formula ]; then
                      case "$*" in *thing*)
                        echo 'Error: Refusing to load formula acme/x/thing from untrusted tap acme/x.' >&2; exit 1 ;;
                      esac
                      shift 3; printf '{"formulae": ['; sep=''
                      for n in "$@"; do
                        printf '%s{"name": "%s", "full_name": "%s", "desc": "Tool",' "$sep" "$n" "$n"
                        printf ' "versions": {"stable": "2"}, "installed": []}'
                        sep=','
                      done
                      echo '], "casks": []}'; exit 0
                    fi
                    """#))
        let module = makeModule(brew)
        module.readSources()
        await module.waitUntilIdle()
        try #require(module.taps.sources?.trust?.formulae == ["acme/x/old-thing"])

        module.search("tool")
        await module.waitUntilIdle()

        #expect(described(module)?.sorted() == ["entr", "jq", "yq"])
        #expect(module.searchResults?.packages.map(\.name).sorted() == ["entr", "jq", "yq", found].sorted())
        withExtendedLifetime(brew) {}
    }

    /// Results must not stay on screen under a query they do not match (e.g. one character).
    @Test func anInvalidQueryClearsTheResults() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(#"search) if [ "$2" = --formula ]; then echo "$3"; fi ;;"#))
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
            BrewScript.wgetOutdated(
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
        let module = await loadedModule(brew)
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

    /// Installed from the results of a description search: the row stays, now installed. Its
    /// description does not contain "async io" as typed, and brew found it when it was not
    /// installed yet.
    @Test func aResultInstalledFromTheListStaysInIt() async throws {
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("nifto-installed-\(UUID())")
        defer { try? FileManager.default.removeItem(at: flag) }
        let installed = BrewScript.formula("foo", installed: true)
        let notInstalled = BrewScript.formula("foo", installed: false)
        let brew = try FakeBrew(
            #"""
            case "$1 $2 $3" in
            "info --json=v2 --installed")
              if [ -e '\#(flag.path)' ]
              then echo '{"formulae": [\#(installed)], "casks": []}'
              else echo '{"formulae": [], "casks": []}'; fi ;;
            "info --json=v2 --formula") echo '{"formulae": [\#(notInstalled)], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --desc --formula") printf '==> Formulae\nfoo: Async I/O lib\n' ;;
            esac
            """#)
        let module = await loadedModule(brew)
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
              echo '{"formulae": [\#(BrewScript.formula("python@3.15", installed: true))], "casks": []}' ;;
            "outdated --json=v2 "*) echo '{"formulae": [], "casks": []}' ;;
            "search --formula python3") echo 'python3' ;;
            esac
            """#)
        let module = await loadedModule(brew)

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
