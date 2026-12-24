// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@testable import Nifto

/// The rows and the notes of the Sources table, without a view.
@Suite("Homebrew source rows")
struct SourceRowsTests {

    // MARK: Fixture: the four sources of `BrewTapTests`, and one with commands only.

    private static let emptyList = BrewTrustList(formulae: [], casks: [])
    private static let sentryCLIAlone = BrewTrustList(formulae: ["getsentry/tools/sentry-cli"], casks: [])

    private static func sentry(isTrusted: Bool = false) -> BrewTap {
        BrewTap(
            name: "getsentry/tools", isOfficial: false, isTrusted: isTrusted,
            remote: "https://github.com/getsentry/homebrew-tools", hasCustomRemote: false,
            formulaNames: ["getsentry/tools/sentry-cli", "getsentry/tools/sentry-wizard"], caskTokens: [],
            commandCount: 0, path: "/opt/homebrew/Library/Taps/getsentry/homebrew-tools")
    }

    private static func acme(
        remote: String? = "https://gitlab.com/acme/homebrew-x.git", formulae: [String] = [],
        casks: [String] = ["acme/x/tool"]
    ) -> BrewTap {
        BrewTap(
            name: "acme/x", isOfficial: false, isTrusted: true, remote: remote, hasCustomRemote: true,
            formulaNames: formulae, caskTokens: casks, commandCount: 1,
            path: "/opt/homebrew/Library/Taps/acme/homebrew-x")
    }

    private static let core = BrewTap(
        name: "homebrew/core", isOfficial: true, isTrusted: true,
        remote: "https://github.com/Homebrew/homebrew-core", hasCustomRemote: false, formulaNames: ["wget"],
        caskTokens: [],
        commandCount: 0, path: "/opt/homebrew/Library/Taps/homebrew/homebrew-core")

    private static let cask = BrewTap(
        name: "homebrew/cask", isOfficial: true, isTrusted: true, remote: "https://example.com/mirror.git",
        hasCustomRemote: true, formulaNames: [], caskTokens: [], commandCount: 0,
        path: "/opt/homebrew/Library/Taps/homebrew/homebrew-cask")

    private static let commands = BrewTap(
        name: "user/cmds", isOfficial: false, isTrusted: false, remote: nil, hasCustomRemote: true, formulaNames: [],
        caskTokens: [], commandCount: 2, path: "/opt/homebrew/Library/Taps/user/homebrew-cmds")

    private static let fixture = [sentry(), core, cask, acme(), commands]

    private static func sources(
        _ taps: [BrewTap] = fixture, trust: BrewTrustList? = emptyList, noRequireTapTrust: Bool = false,
        hasTwoTrustLists: Bool = false
    ) -> TapsStore.Sources {
        TapsStore.Sources(
            taps: taps, trust: trust,
            settings: BrewEnvSettings(
                noRequireTapTrust: noRequireTapTrust, noAutoUpdate: false, bundleCleanupForced: false),
            hasTwoTrustLists: hasTwoTrustLists)
    }

    private static func row(
        _ id: SourceRow.ID, _ sources: TapsStore.Sources, installed: Set<String> = [], hidden: Set<String> = []
    ) throws -> SourceRow {
        let rows = SourceRows.rows(sources, installed: installed, hidden: hidden)
        return try #require(rows.first { $0.id == id })
    }

    private static func child(_ id: SourceRow.ID, of row: SourceRow) throws -> SourceRow {
        try #require(row.children?.first { $0.id == id })
    }

    // MARK: Rows

    @Test func officialSourcesComeFirstWithoutPackages() throws {
        let twins = Self.acme(formulae: ["acme/x/tool"])
        let rows = SourceRows.rows(
            Self.sources([Self.sentry(), Self.core, Self.cask, twins, Self.commands]), installed: [], hidden: [])

        #expect(rows.map(\.name) == ["homebrew/cask", "homebrew/core", "acme/x", "getsentry/tools", "user/cmds"])
        #expect(rows.filter { $0.children == nil }.map(\.name) == ["homebrew/cask", "homebrew/core", "user/cmds"])
        #expect(rows.map(\.trust) == [.official, .official, .trusted, .notTrusted, .notTrusted])
        #expect(rows.map(\.packageCount) == [0, 1, 2, 2, 0])
        #expect(rows.map(\.commandCount) == [0, 0, 1, 0, 2])
        let acme = try #require(rows.first { $0.name == "acme/x" })
        #expect(acme.children?.map(\.id) == ["f:acme/x/tool", "c:acme/x/tool"])
    }

    /// The link in a package's details finds the row to select, however the source is written.
    @Test func aSourceNameFindsItsRow() throws {
        let rows = SourceRows.rows(Self.sources(), installed: [], hidden: [])
        let row = try #require(rows.first { $0.name == "getsentry/tools" })

        #expect(SourceRows.id(ofSource: "Getsentry/homebrew-tools") == row.id)
    }

    @Test(arguments: [
        ("getsentry/tools/sentry-cli", "getsentry/tools"), ("wget", nil), ("homebrew/cask/foo", nil),
        ("Homebrew/core/x", nil),
    ])
    func onlyThirdPartyPackagesNameTheirSource(package: String, source: String?) {
        #expect(SourceRows.source(ofPackage: package) == source)
    }

    /// brew does not give them in order.
    @Test func packagesAreSortedByTheirShortName() throws {
        let tap = Self.acme(formulae: ["acme/x/wide", "acme/x/apple"], casks: ["acme/x/tool"])
        let source = try Self.row("s:acme/x", Self.sources([tap]))

        #expect(source.children?.map(\.name) == ["apple", "tool", "wide"])
    }

    /// A selected package stays in the table's selection once its source is closed, where nobody sees it.
    @Test func onlyOneShownRowIsTheSelectedOne() {
        let rows = SourceRows.rows(Self.sources(), installed: [], hidden: [])
        let source = "s:getsentry/tools"
        let package = "f:getsentry/tools/sentry-cli"
        func selected(_ ids: Set<SourceRow.ID>, expanded: Set<SourceRow.ID> = []) -> SourceRow.ID? {
            SourceRows.selected(ids, in: rows, expanded: expanded)?.id
        }

        #expect(selected([source]) == source)
        #expect(selected([package], expanded: [source]) == package)
        #expect(selected([package]) == nil)
        #expect(selected([source, "s:acme/x"]) == nil)
        // The package is not shown: only one row looks selected.
        #expect(selected([package, "s:acme/x"]) == "s:acme/x")
        #expect(selected([]) == nil)
    }

    @Test func aCaskIsTrustedAndHiddenAsACask() throws {
        let tap = BrewTap(
            name: "acme/x", isOfficial: false, isTrusted: false, remote: nil, hasCustomRemote: false,
            formulaNames: ["acme/x/tool"], caskTokens: ["acme/x/tool"], commandCount: 0, path: "")
        let trust = BrewTrustList(formulae: [], casks: ["acme/x/tool"])
        let source = try Self.row("s:acme/x", Self.sources([tap], trust: trust), hidden: ["c:acme/x/tool"])

        #expect(source.hidden == 1)
        #expect(source.children?.map(\.trust) == [.notTrusted, .trusted])
        #expect(source.children?.map(\.hidden) == [0, 1])
    }

    /// Nifto would not pass this name to brew, so it has no entry of its own.
    @Test func aPackageWithARefusedNameIsTrustedThroughItsSource() throws {
        let name = "acme/x/bad name"
        #expect(BrewTrustTarget(kind: .formula, name: name) == nil)
        let source = try Self.row("s:acme/x", Self.sources([Self.acme(formulae: [name], casks: [])]))

        #expect(source.children?.map(\.trust) == [.trusted])
    }

    @Test func aPackageTrustedAloneShowsInItsRow() throws {
        let source = try Self.row("s:getsentry/tools", Self.sources(trust: Self.sentryCLIAlone))

        #expect(source.trust == .someTrusted(1))
        #expect(try Self.child("f:getsentry/tools/sentry-cli", of: source).trust == .trusted)
        #expect(try Self.child("f:getsentry/tools/sentry-wizard", of: source).trust == .notTrusted)
    }

    @Test func aTrustedSourceTrustsItsPackages() throws {
        let source = try Self.row("s:getsentry/tools", Self.sources([Self.sentry(isTrusted: true)]))

        #expect(source.trust == .trusted)
        #expect(source.children?.map(\.trust) == [.trusted, .trusted])
    }

    @Test func hiddenPackagesAreCounted() throws {
        let source = try Self.row(
            "s:getsentry/tools", Self.sources(), installed: ["f:wget"], hidden: ["f:getsentry/tools/sentry-cli"])

        #expect(source.packageCount == 2)
        #expect(source.hidden == 1)
        let hidden = try Self.child("f:getsentry/tools/sentry-cli", of: source)
        #expect(hidden.hidden == 1)
        // brew leaves it out of the installed packages, but it is on the Mac.
        #expect(hidden.isInstalled)
        #expect(try !Self.child("f:getsentry/tools/sentry-wizard", of: source).isInstalled)
    }

    @Test func aFormulaAndACaskOfTheSameNameAreInstalledApart() throws {
        let twins = Self.acme(formulae: ["acme/x/tool"])
        let source = try Self.row("s:acme/x", Self.sources([twins]), installed: ["f:acme/x/tool"])

        #expect(source.children?.map(\.isInstalled) == [true, false])
    }

    /// brew may refuse a renamed formula under its new name, while `brew list` gives the former one.
    @Test func aHiddenPackageIsNamedByBrewsReason() {
        let renamed = BrewHiddenPackage(
            ref: BrewPackageRef(name: "sentry-cli", kind: .formula),
            reason: "Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.")
        let other = BrewHiddenPackage(ref: BrewPackageRef(name: "Foo", kind: .cask), reason: nil)

        #expect(SourceRows.hiddenNames([renamed, other]) == ["f:getsentry/tools/sentry", "c:foo"])
    }

    @Test func trustFollowsWhatBrewOffers() throws {
        let unavailable = SourceRows.rows(Self.sources(trust: nil), installed: [], hidden: [])
        #expect(unavailable.count == 5)
        #expect(unavailable.allSatisfy { $0.trust == nil })
        #expect(unavailable.flatMap { $0.children ?? [] }.map(\.trust) == [nil, nil, nil])

        let notRequired = SourceRows.rows(Self.sources(noRequireTapTrust: true), installed: [], hidden: [])
        #expect(notRequired.allSatisfy { $0.trust == .notRequired })
        #expect(notRequired.flatMap { $0.children ?? [] }.allSatisfy { $0.trust == .notRequired })
    }

    @Test func theHelpNeverShowsCredentials() throws {
        let withToken = Self.acme(remote: "https://token@gitlab.com/acme/homebrew-x.git")
        #expect(
            try Self.row("s:acme/x", Self.sources([withToken])).help
                == "acme/x — https://gitlab.com/acme/homebrew-x.git")
        #expect(try Self.row("s:acme/x", Self.sources([Self.acme(remote: nil)])).help == "acme/x")
        let sentry = try Self.row("s:getsentry/tools", Self.sources())
        #expect(try Self.child("f:getsentry/tools/sentry-cli", of: sentry).help == "getsentry/tools/sentry-cli")
    }

    // MARK: Notes

    @Test func trustIsRequiredUnlessBrewSaysOtherwise() {
        #expect(Self.sources().requiresTrust)
        #expect(!Self.sources(noRequireTapTrust: true).requiresTrust)
        #expect(!Self.sources(trust: nil).requiresTrust)  // a brew without a trust list
    }

    @Test func notesAppearOnlyWhenTheyApply() {
        #expect(SourceRows.notes(Self.sources()).isEmpty)
        #expect(SourceRows.notes(Self.sources(noRequireTapTrust: true)) == [.notRequired])
        #expect(SourceRows.notes(Self.sources(trust: nil)) == [.notAvailable])
        #expect(SourceRows.notes(Self.sources(hasTwoTrustLists: true)) == [.twoLists])
        #expect(SourceRows.notes(Self.sources([Self.core, Self.cask])) == [.onlyOfficial])
        #expect(SourceRows.notes(Self.sources([])) == [.onlyOfficial])
        #expect(SourceRows.notes(Self.sources(trust: nil, noRequireTapTrust: true)) == [.notAvailable])
        #expect(
            SourceRows.notes(Self.sources([], trust: nil, hasTwoTrustLists: true))
                == [.notAvailable, .twoLists, .onlyOfficial])
    }
}
