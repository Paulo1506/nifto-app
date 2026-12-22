// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("BrewTap")
struct BrewTapTests {

    /// Synthetic, on the shape of `brew tap-info --json --installed` (`tap.rb:1253-1276`, Homebrew 7.0.21). `private`
    /// holds a wrong type and `future_key` is unknown: neither may matter.
    private static let fixture = #"""
        [
          {"name":"getsentry/tools","user":"getsentry","repo":"tools",
           "path":"/opt/homebrew/Library/Taps/getsentry/homebrew-tools","installed":true,"official":false,
           "trusted":false,"formula_names":["getsentry/tools/sentry-cli","getsentry/tools/sentry-wizard"],
           "cask_tokens":[],"command_files":[],"remote":"https://github.com/getsentry/homebrew-tools",
           "custom_remote":false,"private":"x"},
          {"name":"homebrew/core","user":"Homebrew","repo":"core",
           "path":"/opt/homebrew/Library/Taps/homebrew/homebrew-core","installed":true,"official":true,"trusted":true,
           "formula_names":[],"cask_tokens":[],"remote":"https://github.com/Homebrew/homebrew-core",
           "custom_remote":false},
          {"name":"homebrew/cask","user":"Homebrew","repo":"cask",
           "path":"/opt/homebrew/Library/Taps/homebrew/homebrew-cask","installed":true,"official":true,"trusted":true,
           "formula_names":[],"cask_tokens":[],"remote":"https://example.com/mirror.git","custom_remote":true},
          {"name":"acme/x","user":"acme","repo":"x","path":"/opt/homebrew/Library/Taps/acme/homebrew-x",
           "installed":true,"official":false,"formula_names":[],"cask_tokens":["acme/x/tool"],
           "command_files":["/opt/homebrew/Library/Taps/acme/homebrew-x/cmd/brew-y.rb"],
           "remote":"https://gitlab.com/acme/homebrew-x.git","custom_remote":true,"trusted":true,"future_key":1}
        ]
        """#

    private static let gitlab = "https://gitlab.com/acme/homebrew-x.git"

    private static func taps(_ json: String) throws -> [BrewTap] {
        try BrewParser.taps(from: Data(json.utf8))
    }

    /// The only tap of a one-element array.
    private static func tap(_ fields: String) throws -> BrewTap {
        try #require(try taps("[{\(fields)}]").first)
    }

    /// A tap built without JSON; `remote` is a custom one when given.
    private static func tap(
        _ name: String, isOfficial: Bool = false, isTrusted: Bool = false, customRemote: String? = nil
    ) -> BrewTap {
        BrewTap(
            name: name, isOfficial: isOfficial, isTrusted: isTrusted,
            remote: customRemote ?? "https://github.com/\(name)", hasCustomRemote: customRemote != nil,
            formulaNames: [], caskTokens: [], commandCount: 0, path: "/taps/\(name)")
    }

    private static func target(_ kind: BrewTrustTarget.Kind, _ name: String) throws -> BrewTrustTarget {
        try #require(BrewTrustTarget(kind: kind, name: name))
    }

    /// Both forms brew writes for `acme/x` on its GitLab remote; the "c" entry is another spelling of that remote.
    private static let bothForms = BrewTrustList(
        formulae: ["acme/x/a", "\(gitlab)/b", "https://gitlab.com/acme/homebrew-x/c"],
        casks: ["acme/x/tool", "\(gitlab)/tool"])

    // MARK: Reading

    @Test func readsTheInstalledSources() throws {
        let taps = try Self.taps(Self.fixture)
        #expect(taps.map(\.name) == ["getsentry/tools", "homebrew/core", "homebrew/cask", "acme/x"])

        let sentry = try #require(taps.first)
        #expect(sentry.formulaNames == ["getsentry/tools/sentry-cli", "getsentry/tools/sentry-wizard"])
        #expect(sentry.caskTokens.isEmpty)
        #expect(sentry.commandCount == 0)
        #expect(!sentry.isTrusted)
        #expect(!sentry.hasCustomRemote)
        #expect(sentry.path == "/opt/homebrew/Library/Taps/getsentry/homebrew-tools")

        let acme = try #require(taps.last)
        #expect(acme.remote == Self.gitlab)
        #expect(acme.hasCustomRemote)
        #expect(acme.isTrusted)
        #expect(acme.caskTokens == ["acme/x/tool"])
        #expect(acme.commandCount == 1)

        #expect(taps.filter(\.isOfficial).map(\.name) == ["homebrew/core", "homebrew/cask"])
    }

    @Test func officialFollowsBrewsTrustForCoreAndCask() throws {
        let mirror = #""remote":"https://example.com/mirror.git","custom_remote":true"#
        #expect(
            try Self.tap(#""name":"homebrew/core","official":true,"trusted":true,"remote":"r","custom_remote":false"#)
                .isOfficial)
        #expect(try Self.tap(#""name":"homebrew/cask","official":true,"trusted":true,\#(mirror)"#).isOfficial)
        #expect(try !Self.tap(#""name":"homebrew/cask","official":true,"trusted":false,\#(mirror)"#).isOfficial)
        #expect(try !Self.tap(#""name":"homebrew/extra","official":true,"trusted":true,\#(mirror)"#).isOfficial)
        // Without an address brew says `custom_remote` true, and still counts the source as official.
        let noAddress = #""name":"homebrew/extra","official":true,"trusted":true,"custom_remote":true"#
        #expect(try Self.tap(noAddress).isOfficial)
        #expect(try Self.tap(noAddress + #","remote":"""#).isOfficial)
        #expect(
            try !Self.tap(#""name":"acme/x","official":false,"trusted":true,"remote":"r","custom_remote":false"#)
                .isOfficial)
    }

    @Test func readsTolerantly() throws {
        let bare = try Self.tap(#""name":"a/b","private":"x","future_key":{}"#)
        #expect(!bare.isTrusted)
        #expect(!bare.isOfficial)
        #expect(bare.remote == nil)
        #expect(try Self.taps("[]").isEmpty)
        #expect(try Self.taps(#"[{"path":"/x"},{"name":"a/b"}]"#).map(\.name) == ["a/b"])
        #expect(throws: BrewParser.ParseError.self) { try Self.taps("Error: no") }
    }

    @Test func readsASourceWithCommandsOnly() throws {
        let tap = try Self.tap(
            #""name":"user/cmds","formula_names":[],"cask_tokens":[],"command_files":["/t/cmd/a.rb","/t/cmd/b.rb"]"#)
        #expect(tap.commandCount == 2)
        #expect(tap.formulaNames.isEmpty)
        #expect(tap.caskTokens.isEmpty)
    }

    // MARK: Trust

    @Test func computesEachTrustState() {
        let empty = BrewTrustList(formulae: [], casks: [])
        let some = BrewTrustList(formulae: ["acme/x/a", "\(Self.gitlab)/b"], casks: [])
        let acme = Self.tap("acme/x", customRemote: Self.gitlab)
        let core = Self.tap("homebrew/core", isOfficial: true, isTrusted: true)
        let trusted = Self.tap("acme/x", isTrusted: true)

        #expect(BrewTapTrust.of(core, list: nil, trustRequired: false) == .notAvailable)
        #expect(BrewTapTrust.of(core, list: empty, trustRequired: false) == .notRequired)
        #expect(BrewTapTrust.of(core, list: empty, trustRequired: true) == .official)
        #expect(BrewTapTrust.of(trusted, list: empty, trustRequired: true) == .whole)
        #expect(BrewTapTrust.of(acme, list: some, trustRequired: true) == .some(2))
        #expect(BrewTapTrust.of(acme, list: empty, trustRequired: true) == .none)
    }

    @Test func countsPackageEntriesInBothForms() {
        let acme = Self.tap("acme/x", customRemote: Self.gitlab)
        // a, b and the cask "tool", written in both forms.
        #expect(Self.bothForms.packageEntryCount(of: acme) == 3)

        let longer = BrewTrustList(
            formulae: Self.bothForms.formulae.union(["acme/x/a/b", "acme/x/"]), casks: Self.bothForms.casks)
        #expect(longer.packageEntryCount(of: acme) == 3)

        // The same name as a formula and as a cask is two packages.
        let twoKinds = BrewTrustList(formulae: ["acme/x/tool"], casks: ["acme/x/tool"])
        #expect(twoKinds.packageEntryCount(of: acme) == 2)

        // On its default remote, brew names a source's packages by "user/repo" only.
        let sentry = BrewTap(
            name: "getsentry/tools", isOfficial: false, isTrusted: false,
            remote: "https://github.com/getsentry/homebrew-tools", hasCustomRemote: false,
            formulaNames: [], caskTokens: [], commandCount: 0, path: "")
        let byAddress = BrewTrustList(formulae: ["https://github.com/getsentry/homebrew-tools/x"], casks: [])
        #expect(byAddress.packageEntryCount(of: sentry) == 0)
    }

    @Test func ownEntryAndTrustOfAPackage() throws {
        let acme = Self.tap("acme/x", customRemote: Self.gitlab)
        let trustedAcme = Self.tap("acme/x", isTrusted: true, customRemote: Self.gitlab)
        let list = Self.bothForms

        let tool = try Self.target(.cask, "acme/x/tool")
        #expect(list.hasOwnEntry(tool, in: acme))
        #expect(list.trusts(tool, in: acme))
        #expect(list.hasOwnEntry(try Self.target(.formula, "acme/x/b"), in: acme))
        // The kind counts: "tool" is a cask, not a formula.
        #expect(!list.hasOwnEntry(try Self.target(.formula, "acme/x/tool"), in: acme))

        let unlisted = try Self.target(.formula, "acme/x/c")
        #expect(!list.hasOwnEntry(unlisted, in: acme))
        #expect(!list.trusts(unlisted, in: acme))
        #expect(list.trusts(unlisted, in: trustedAcme))

        // Its short name "a" is listed for acme/x, but it is a package of another source.
        #expect(!list.hasOwnEntry(try Self.target(.formula, "getsentry/tools/a"), in: acme))

        let source = try Self.target(.tap, "acme/x")
        #expect(!list.hasOwnEntry(source, in: acme))
        #expect(!list.trusts(source, in: acme))
        #expect(list.trusts(source, in: trustedAcme))
    }

    /// The list is lowercase; the target, the source's name and its address may not be.
    @Test func matchesEntriesInAnyLetterCase() throws {
        let acme = Self.tap("Acme/X", customRemote: "https://GitLab.com/Acme/homebrew-X.git")
        #expect(Self.bothForms.packageEntryCount(of: acme) == 3)
        #expect(Self.bothForms.hasOwnEntry(try Self.target(.cask, "ACME/x/Tool"), in: acme))
        #expect(Self.bothForms.hasOwnEntry(try Self.target(.formula, "Acme/X/B"), in: acme))
    }
}
