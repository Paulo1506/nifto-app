// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Which question a row of the Sources table or a hidden package gets, what it says, and what Install says.
@MainActor
@Suite("Trust questions")
struct TrustQuestionTests {

    // MARK: Fixture

    private static let gitlab = "https://gitlab.com/acme/homebrew-x.git"
    private static let sentry = "getsentry/tools"
    private static let cli = "getsentry/tools/sentry-cli"
    private static let wizard = "getsentry/tools/sentry-wizard"
    private static let tool = "acme/x/tool"

    /// `homebrew/old` is official without being trusted, unlike `homebrew/core`: only the first shows that official
    /// sources are left out as such.
    private static func sources(
        formulae: Set<String> = [], casks: Set<String> = [], sentryTrusted: Bool = false, acmeTrusted: Bool = false,
        noRequireTapTrust: Bool = false
    ) -> TapsStore.Sources {
        TapsStore.Sources(
            taps: [
                tap("homebrew/core", isOfficial: true, isTrusted: true),
                tap("homebrew/old", isOfficial: true, isTrusted: false),
                tap(sentry, isTrusted: sentryTrusted, formulae: [cli, wizard]),
                tap("acme/x", isTrusted: acmeTrusted, customRemote: gitlab, casks: [tool]),
            ],
            trust: BrewTrustList(formulae: formulae, casks: casks),
            settings: BrewEnvSettings(
                noRequireTapTrust: noRequireTapTrust, noAutoUpdate: false, bundleCleanupForced: false),
            hasTwoTrustLists: false)
    }

    private static func tap(
        _ name: String, isOfficial: Bool = false, isTrusted: Bool, customRemote: String? = nil,
        formulae: [String] = [], casks: [String] = []
    ) -> BrewTap {
        BrewTap(
            name: name, isOfficial: isOfficial, isTrusted: isTrusted, remote: customRemote,
            hasCustomRemote: customRemote != nil, formulaNames: formulae, caskTokens: casks, commandCount: 0, path: "")
    }

    private static func package(_ name: String, _ kind: BrewPackageKind = .formula) -> BrewPackage {
        BrewPackage(
            kind: kind, name: name, displayName: BrewPackageRef.shortName(name), summary: nil,
            installedVersion: "1", latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
    }

    /// The row with this id: "s:user/repo", "f:user/repo/name" or "c:user/repo/name".
    private func row(
        _ id: SourceRow.ID, in sources: TapsStore.Sources, installed: Set<SourceRow.ID> = [],
        hidden: Set<SourceRow.ID> = []
    ) throws -> SourceRow {
        let rows = SourceRows.rows(sources, installed: installed, hidden: hidden)
        return try #require(rows.flatMap { [$0] + ($0.children ?? []) }.first { $0.id == id })
    }

    private func trust(_ id: SourceRow.ID, in sources: TapsStore.Sources) throws -> TrustQuestion? {
        TrustQuestion.trust(try row(id, in: sources), in: sources)
    }

    private func stopTrusting(
        _ id: SourceRow.ID, in sources: TapsStore.Sources, installed: [BrewPackage] = []
    ) throws -> TrustQuestion? {
        TrustQuestion.stopTrusting(try row(id, in: sources), in: sources, installed: installed)
    }

    private func target(_ kind: BrewTrustTarget.Kind, _ name: String) throws -> BrewTrustTarget {
        try #require(BrewTrustTarget(kind: kind, name: name))
    }

    // MARK: Which question

    @Test func aPackageIsTrustedOnlyWhenItIsNot() throws {
        let question = try #require(try trust("f:\(Self.cli)", in: Self.sources()))
        #expect(question.act == .trust(try target(.formula, Self.cli)))
        #expect(String(localized: question.title) == "Trust sentry-cli from getsentry/tools?")
        #expect(String(localized: question.button) == "Trust")

        #expect(try trust("f:\(Self.cli)", in: Self.sources(formulae: [Self.cli])) == nil)
    }

    @Test func aPartlyTrustedSourceCanBeTrustedWhole() throws {
        let question = try #require(try trust("s:\(Self.sentry)", in: Self.sources(formulae: [Self.cli])))
        #expect(question.act == .trust(try target(.tap, Self.sentry)))
        #expect(String(localized: question.title) == "Trust all packages from getsentry/tools?")
        #expect(String(localized: question.button) == "Trust Source")
    }

    @Test func noQuestionWithoutTrust() throws {
        for id in ["s:homebrew/core", "s:homebrew/old"] {
            #expect(try trust(id, in: Self.sources()) == nil)
            #expect(try stopTrusting(id, in: Self.sources()) == nil)
        }

        let listed = Self.sources(formulae: [Self.cli])
        let withoutTrustCommand = TapsStore.Sources(
            taps: listed.taps, trust: nil, settings: .none, hasTwoTrustLists: false)
        let notRequired = Self.sources(noRequireTapTrust: true)
        let listedNotRequired = Self.sources(formulae: [Self.cli], noRequireTapTrust: true)
        for id in ["s:\(Self.sentry)", "f:\(Self.cli)"] {
            #expect(try trust(id, in: withoutTrustCommand) == nil)
            #expect(try stopTrusting(id, in: withoutTrustCommand) == nil)
            #expect(try trust(id, in: notRequired) == nil)
            #expect(try stopTrusting(id, in: listedNotRequired) == nil)
        }
    }

    @Test func aPackageTrustedThroughItsSourceHasNoPackageQuestion() throws {
        let whole = Self.sources(sentryTrusted: true)
        #expect(try stopTrusting("f:\(Self.cli)", in: whole) == nil)
        #expect(try trust("f:\(Self.cli)", in: whole) == nil)
        // Its own entry too: removing it would change nothing.
        let both = Self.sources(formulae: [Self.cli], sentryTrusted: true)
        #expect(try stopTrusting("f:\(Self.cli)", in: both) == nil)
        #expect(try stopTrusting("s:\(Self.sentry)", in: whole)?.act == .untrust(target(.tap, Self.sentry)))
        // Not trusted at all: nothing to stop.
        #expect(try stopTrusting("f:\(Self.cli)", in: Self.sources()) == nil)
    }

    /// brew lists its packages under the address.
    @Test func aSourceOnAnotherAddressGetsItsQuestions() throws {
        let listed = Self.sources(casks: ["\(Self.gitlab)/tool"])
        #expect(try stopTrusting("c:\(Self.tool)", in: listed)?.act == .untrust(target(.cask, Self.tool)))
        #expect(try trust("c:\(Self.tool)", in: listed) == nil)
        #expect(try trust("s:acme/x", in: listed)?.act == .trust(target(.tap, "acme/x")))
        #expect(
            try stopTrusting("s:acme/x", in: Self.sources(acmeTrusted: true))?.act == .untrust(target(.tap, "acme/x")))
    }

    @Test func aSourceIsAskedOnlyWhatItCanDo() throws {
        let id = "s:\(Self.sentry)"
        #expect(
            try stopTrusting(id, in: Self.sources(formulae: [Self.cli]))?.act == .untrust(target(.tap, Self.sentry)))
        #expect(try stopTrusting(id, in: Self.sources()) == nil)
        #expect(try trust(id, in: Self.sources(sentryTrusted: true)) == nil)
    }

    // MARK: What it says

    @Test func stoppingASourceNamesWhatWillHide() throws {
        let installed = [
            Self.package(Self.cli), Self.package(Self.wizard), Self.package("wget"), Self.package(Self.tool, .cask),
        ]
        let whole = Self.sources(sentryTrusted: true, acmeTrusted: true)
        let withAnEntry = Self.sources(formulae: [Self.cli])
        func messages(
            _ id: SourceRow.ID, in sources: TapsStore.Sources, _ installed: [BrewPackage]
        ) throws -> [String]? {
            try stopTrusting(id, in: sources, installed: installed)?.messages.map { String(inflecting: $0) }
        }
        let source = "s:\(Self.sentry)"
        let names = ListFormatter.localizedString(byJoining: ["sentry-cli", "sentry-wizard"])
        let hidden = "Homebrew will hide 2 installed packages: \(names)."
        let last = "Packages you trusted one by one are removed from the list too."

        #expect(try messages(source, in: whole, installed) == [hidden])
        #expect(try messages(source, in: withAnEntry, installed) == [hidden, last])
        #expect(try messages("s:acme/x", in: whole, installed) == ["Homebrew will not find updates for tool."])
        #expect(try messages(source, in: withAnEntry, []) == [last])
        #expect(try messages(source, in: whole, []) == [])
        // A package trusted, then its whole source: its own entry goes too.
        let both = Self.sources(formulae: [Self.cli], sentryTrusted: true)
        #expect(try messages(source, in: both, []) == [last])
    }

    /// Names are compared in lowercase, whatever the spelling given.
    @Test func aSourceNameMayHaveCapitals() throws {
        let name = "Acme/Caps/Thing"
        let sources = TapsStore.Sources(
            taps: [Self.tap("Acme/Caps", isTrusted: false, formulae: [name])],
            trust: BrewTrustList(formulae: ["acme/caps/thing"], casks: []), settings: .none, hasTwoTrustLists: false)

        #expect(try stopTrusting("f:acme/caps/thing", in: sources)?.act == .untrust(target(.formula, name)))
        let question = try stopTrusting("s:acme/caps", in: sources, installed: [Self.package(name)])
        #expect(
            question?.messages.first.map { String(inflecting: $0) } == "Homebrew will hide 1 installed package: Thing.")
    }

    @Test func aPackageNotInstalledGetsTheOtherMessage() throws {
        let sources = Self.sources(formulae: [Self.cli], casks: ["\(Self.gitlab)/tool"])
        func messages(
            _ id: SourceRow.ID, installed: Set<SourceRow.ID> = [], hidden: Set<SourceRow.ID> = []
        ) throws -> [String]? {
            let row = try row(id, in: sources, installed: installed, hidden: hidden)
            return TrustQuestion.stopTrusting(row, in: sources, installed: [])?.messages.map { String(localized: $0) }
        }
        let formula = "f:\(Self.cli)"
        let cask = "c:\(Self.tool)"
        let willHide = "It stays installed, but Homebrew will hide it until you trust it again."

        #expect(try messages(formula) == ["Installing it adds it back to Homebrew's trust list."])
        #expect(try messages(formula, installed: [formula]) == [willHide])
        #expect(
            try messages(cask, installed: [cask])
                == ["It stays installed, but Homebrew will not find its updates until you trust it again."])
        // Installed, but brew hides it: the package list does not have it.
        #expect(try messages(formula, hidden: [formula]) == [willHide])
    }

    // MARK: A package brew hides

    @Test func aRefusalGetsTheRightQuestion() throws {
        let formula = try target(.formula, Self.cli)
        let ofPackage = TrustQuestion.trust(formula)
        #expect(ofPackage.act == .trust(formula))
        #expect(String(localized: ofPackage.title) == "Trust sentry-cli from getsentry/tools?")
        #expect(String(localized: ofPackage.button) == "Trust")

        let tap = try target(.tap, Self.sentry)
        let ofSource = TrustQuestion.trust(tap)
        #expect(ofSource.act == .trust(tap))
        #expect(String(localized: ofSource.title) == "Trust all packages from getsentry/tools?")
        #expect(String(localized: ofSource.button) == "Trust Source")
    }

    /// `brew list` still gives the former name of a renamed formula; brew refuses the new one, the one to trust.
    @Test(.timeLimit(.minutes(1))) func trustingAHiddenPackageUsesBrewsName() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)
        let hidden = BrewHiddenPackage(
            ref: BrewPackageRef(name: Self.cli, kind: .formula),
            reason: "Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.")

        TrustQuestion.trust(try #require(hidden.trustTarget)).perform(on: module)
        await module.waitUntilIdle()

        #expect(brew.fake.calls.first == "trust --formula getsentry/tools/sentry")
        withExtendedLifetime(brew) {}
    }

    // MARK: What Install says

    private func installTrusts(
        _ name: String, _ kind: BrewPackageKind = .formula, in sources: TapsStore.Sources?
    ) -> String? {
        TrustQuestion.installTrusts(BrewPackageRef(name: name, kind: kind), in: sources)
    }

    @Test func installingFromAnUntrustedSourceIsSaid() {
        #expect(installTrusts(Self.cli, in: Self.sources()) == Self.sentry)
    }

    @Test func nothingIsSaidWhenAlreadyTrusted() {
        #expect(installTrusts(Self.cli, in: Self.sources(formulae: [Self.cli])) == nil)
        #expect(installTrusts(Self.cli, in: Self.sources(sentryTrusted: true)) == nil)

        // On another address, brew lists the package, or the whole source, under that address.
        #expect(installTrusts(Self.tool, .cask, in: Self.sources(casks: ["\(Self.gitlab)/tool"])) == nil)
        #expect(installTrusts(Self.tool, .cask, in: Self.sources(acmeTrusted: true)) == nil)
        #expect(installTrusts(Self.tool, .cask, in: Self.sources()) == "acme/x")

        // The formula of the same name is another package.
        #expect(installTrusts(Self.tool, .cask, in: Self.sources(formulae: [Self.tool])) == "acme/x")
    }

    @Test func nothingIsSaidOtherwise() {
        #expect(installTrusts("wget", in: Self.sources()) == nil)
        #expect(installTrusts("homebrew/old/thing", in: Self.sources()) == nil)
        #expect(installTrusts("other/tap/thing", in: Self.sources()) == nil)
        #expect(installTrusts(Self.cli, in: nil) == nil)
        #expect(installTrusts(Self.cli, in: Self.sources(noRequireTapTrust: true)) == nil)
        let withoutTrustCommand = TapsStore.Sources(
            taps: Self.sources().taps, trust: nil, settings: .none, hasTwoTrustLists: false)
        #expect(installTrusts(Self.cli, in: withoutTrustCommand) == nil)
    }
}
