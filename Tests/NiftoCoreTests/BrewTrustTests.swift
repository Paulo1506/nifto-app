// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("BrewTrust")
struct BrewTrustTests {

    /// Synthetic, on the shape of `brew trust --json=v1` (`cmd/trust.rb`, Homebrew 7.0.21): a package of a tap on a
    /// custom remote, an uppercase entry brew never prints (to prove the lowercasing), a repeated entry, and the
    /// tap and command entries, which are not read.
    private static let fixture = Data(
        """
        {
          "taps": ["getsentry/tools"],
          "formulae": ["Acme/Tap/Foo", "https://gitlab.com/acme/homebrew-private/bar", "acme/tap/foo"],
          "casks": ["acme/tap/tool"],
          "commands": ["acme/tap/x"]
        }
        """.utf8)

    private static func target(_ kind: BrewTrustTarget.Kind, _ name: String) throws -> BrewTrustTarget {
        try #require(BrewTrustTarget(kind: kind, name: name))
    }

    @Test func readsTheTrustList() throws {
        let list = try BrewParser.trustList(from: Self.fixture)
        #expect(list.formulae == ["acme/tap/foo", "https://gitlab.com/acme/homebrew-private/bar"])
        #expect(list.casks == ["acme/tap/tool"])
    }

    @Test func lowercasesEveryEntry() {
        let list = BrewTrustList(formulae: ["A/B/C"], casks: ["A/B/D"])
        #expect(list == BrewTrustList(formulae: ["a/b/c"], casks: ["a/b/d"]))
    }

    @Test func readsAPartialTrustList() throws {
        let empty = BrewTrustList(formulae: [], casks: [])
        #expect(try BrewParser.trustList(from: Data("{}".utf8)) == empty)
        #expect(try BrewParser.trustList(from: Data(#"{"formulae":[],"x":1}"#.utf8)) == empty)
        #expect(try BrewParser.trustList(from: Data(#"{"casks":null}"#.utf8)) == empty)
        #expect(throws: BrewParser.ParseError.self) { try BrewParser.trustList(from: Data("[1]".utf8)) }
    }

    @Test func targetsMatchTheirKind() throws {
        #expect(BrewTrustTarget(kind: .tap, name: "x/y/z") == nil)
        #expect(BrewTrustTarget(kind: .formula, name: "wget") == nil)
        #expect(BrewTrustTarget(kind: .cask, name: "x/y") == nil)
        let cask = try Self.target(.cask, "acme/tap/foo")
        #expect(cask.flag == "--cask")
        #expect(cask.tapName == "acme/tap")
        #expect(cask.shortName == "foo")
        let uppercase = try Self.target(.formula, "Acme/Tap/Foo")
        #expect(uppercase.name == "Acme/Tap/Foo")
        #expect(uppercase.tapName == "Acme/Tap")
        let tap = try Self.target(.tap, "acme/tap")
        #expect(tap.flag == "--tap")
        #expect(tap.tapName == "acme/tap")
        #expect(tap.shortName == "acme/tap")
        #expect(try Self.target(.formula, "acme/tap/foo").flag == "--formula")
    }

    // MARK: brew's refusal

    /// What Homebrew 7.0.21 prints (`trust.rb:540-541`) for sentry-cli, renamed to sentry, without "Error: ".
    private static let refusal = """
        Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.
        Run `brew trust --formula getsentry/tools/sentry` or `brew trust getsentry/tools` to trust it.
        """

    @Test func readsBrewsRefusal() throws {
        let target = try #require(BrewTrustTarget(refusal: Self.refusal))
        #expect(target.kind == .formula)
        #expect(target.name == "getsentry/tools/sentry")
        #expect(target.tapName == "getsentry/tools")
        let line = "Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools."
        #expect(BrewTrustTarget(refusal: line + "  ") == target)
        #expect(BrewTrustTarget(refusal: line + "\r\nRun it.") == target)
    }

    @Test func readsACaskRefusal() throws {
        let line = "Refusing to load cask acme/x/tool from untrusted tap acme/x."
        #expect(BrewTrustTarget(refusal: line) == (try Self.target(.cask, "acme/x/tool")))
        let uppercase = "Refusing to load cask Acme/X/Tool from untrusted tap Acme/X."
        #expect(BrewTrustTarget(refusal: uppercase)?.name == "Acme/X/Tool")
    }

    @Test func ignoresOtherReasons() {
        let others = [
            "No available formula with the name \"x\".",
            "Refusing to load formula sentry.",
            "Refusing to load command acme/x/y from untrusted tap acme/x.",
            "Refusing to load formula from untrusted tap mytap/tools.",
            "Refusing to load formula acme/x/y from untrusted tap other/z.",
            "Refusing to load formula -x/y/z from untrusted tap -x/y.",
            // The sentence is the whole first line, with the tap and the final dot.
            "Skipped: Refusing to load formula acme/x/y from untrusted tap acme/x.",
            "Something else.\nRefusing to load formula acme/x/y from untrusted tap acme/x.",
            "Refusing to load formula acme/x/y from untrusted tap acme/x",
            "Refusing to load formula acme/x/y from untrusted tapacme/x.",
            "Refusing to load formula acme/x/y from untrusted tap.",
        ]
        for reason in others {
            #expect(BrewTrustTarget(refusal: reason) == nil, "\(reason)")
        }
    }

    @Test func aRenamedPackageTrustsBrewsName() {
        let ref = BrewPackageRef(name: "getsentry/tools/sentry-cli", kind: .formula)
        #expect(BrewHiddenPackage(ref: ref, reason: Self.refusal).trustTarget?.name == "getsentry/tools/sentry")
    }

    @Test func noReasonNoTarget() {
        let ref = BrewPackageRef(name: "acme/x/tool", kind: .cask)
        #expect(BrewHiddenPackage(ref: ref, reason: nil).trustTarget == nil)
    }
}
