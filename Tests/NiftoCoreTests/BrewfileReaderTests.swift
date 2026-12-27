// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

/// With Homebrew's own Ruby: without Homebrew, these tests fail.
@Suite("Brewfile reader", .timeLimit(.minutes(2)))
struct BrewfileReaderTests {
    private static let arm = BrewfileHost(architecture: .arm)
    private static let intel = BrewfileHost(architecture: .intel)

    private func document(_ text: String, host: BrewfileHost = arm) async throws -> BrewfileDocument {
        try await BrewfileReader(ruby: HomebrewRuby.url.value).read(Data(text.utf8), host: host)
    }

    private func names(_ text: String) async throws -> [String] {
        try await document(text).entries.map(\.name)
    }

    private func entry(
        _ kind: BrewfileEntry.Kind, _ name: String, line: Int, remote: String? = nil, pin: Bool = false,
        leftOut: [String] = []
    ) -> BrewfileEntry {
        BrewfileEntry(kind: kind, name: name, line: line, remote: remote, pin: pin, optionsLeftOut: leftOut)
    }

    // MARK: Entries

    @Test func readsWhatBrewDumpWrites() async throws {
        let text = """
            tap "acme/tap"
            brew "wget", link: false
            cask "firefox", args: { appdir: "~/Apps" }
            brew 'jq', pin: true
            tap "deskflow/tap", trusted: true
            tap "getsentry/tools", trusted: { formulae: ["sentry-cli"] }
            # Sentry's setup wizard
            brew "getsentry/tools/sentry-wizard", trusted: true
            \tbrew "a", pin: "yes"\u{20}\u{20}
            brew "b", restart_service: :changed, args: ["x", "y"], link: true, pin: true
            """
        let document = try await document(text)
        #expect(
            document.entries == [
                entry(.tap, "acme/tap", line: 1),
                entry(.formula, "wget", line: 2, leftOut: ["link"]),
                entry(.cask, "firefox", line: 3, leftOut: ["args"]),
                entry(.formula, "jq", line: 4, pin: true),
                entry(.tap, "deskflow/tap", line: 5, leftOut: ["trusted"]),
                entry(.tap, "getsentry/tools", line: 6, leftOut: ["trusted"]),
                entry(.formula, "getsentry/tools/sentry-wizard", line: 8, leftOut: ["trusted"]),
                entry(.formula, "a", line: 9, leftOut: ["pin"]),
                entry(.formula, "b", line: 10, pin: true, leftOut: ["restart_service", "args", "link"]),
            ])
        #expect(document.skipped.isEmpty)
    }

    @Test func aTapAddressIsRead() async throws {
        let document = try await document(#"tap "u/r", "https://gitlab.com/u/r.git""#)
        #expect(document.entries == [entry(.tap, "u/r", line: 1, remote: "https://gitlab.com/u/r.git")])
    }

    @Test(arguments: ["", "# only\n\n  # comments\n"])
    func emptyFile(_ text: String) async throws {
        #expect(try await document(text) == BrewfileDocument(entries: [], skipped: []))
    }

    @Test func anEntryOverSeveralLinesIsRead() async throws {
        let document = try await document("brew \"a\",\n  link: true,\n  pin: true\nbrew \"b\"")
        #expect(
            document.entries == [
                entry(.formula, "a", line: 1, pin: true, leftOut: ["link"]), entry(.formula, "b", line: 4),
            ])
    }

    @Test func theLastPinCounts() async throws {
        let document = try await document("brew \"a\", pin: true, pin: false\nbrew \"b\", pin: false, pin: true")
        #expect(document.entries.map(\.pin) == [false, true])
    }

    @Test func aCommentAfterAnEntryIsDropped() async throws {
        #expect(try await document(#"brew "a" # note "b"#).entries == [entry(.formula, "a", line: 1)])
    }

    @Test func bomAndCRLFAreAccepted() async throws {
        let text = "system \"x\"\ntap \"u/r\"\n\nif x\nbrew \"a\"\nend\nbrew \"b\"\n"
        let windows = "\u{FEFF}" + text.replacingOccurrences(of: "\n", with: "\r\n")
        let document = try await document(text)
        #expect(document.entries.map(\.name) == ["u/r", "b"])
        #expect(document.skipped.map(\.text) == ["system \"x\"", "if x"])
        #expect(try await self.document(windows) == document)
    }

    // MARK: Conditions

    @Test func trailingConditionsAreEvaluated() async throws {
        let text = """
            brew "jq" if OS.mac?
            cask "x" if OS.linux?
            brew "y" unless Hardware::CPU.intel?
            brew "z" if Hardware::CPU.arm?
            """
        let onArm = try await document(text)
        #expect(onArm.entries.map(\.name) == ["jq", "y", "z"])
        #expect(onArm.skipped.map(\.line) == [2])

        let onIntel = try await document(text, host: Self.intel)
        #expect(onIntel.entries.map(\.name) == ["jq"])
        #expect(onIntel.skipped.map(\.line) == [2, 3, 4])
        #expect(onIntel.skipped.allSatisfy { $0.reason == .notForThisMac })
    }

    @Test func aConditionCountsBeforeTheOtherReasons() async throws {
        let text = """
            mas "X", id: 1 if OS.linux?
            cask_args appdir: "~/A" if OS.linux?
            brew "-x" if OS.linux?
            """
        #expect(try await document(text).skipped.map(\.reason) == [.notForThisMac, .notForThisMac, .notForThisMac])
    }

    // MARK: Statements not imported

    @Test(arguments: [
        #"system "x""#, "`x`", "brew `x`", ##"brew "a#{b}""##, ##"brew "a#@b""##, #"brew ENV["X"]"#,
        #"brew("a")"#, #"foo.brew "a""#, #"brew "a" do end"#, #"brew "a", &x"#, #"brew "a", args: ARGV"#,
        ##"brew "a", args: ["#{b}"]"##, #"brew "a", args: { x: y }"#, #"brew "a", **x"#, #"brew "a", { pin: true }"#,
        #"brew "a\rb""#, #"brew 'a\b'"#, #"brew "a" "b""#, "brew ?a", "brew %q(a)", #"brew "a", "b""#,
        #"brew "a", :pin => true"#, #"brew "a" if ENV"#, #"brew "a" if é"#, #"brew "a", link: "b\n""#,
        ##"brew "a", "#{b}": 1"##, #"brew "a" if OS.mac? && x"#,
        #"brew "a" if OS.mac? unless x"#, #"brew "a" while OS.mac?"#, #"brew "a" rescue x"#, #"x = brew "a""#,
        #"if OS.mac? then brew "a" end"#, #"if OS.mac? then brew "a" else x end"#, #"OS.mac? ? (brew "a") : x"#,
        #"tap "u/r", "https://#{x}""#, #"tap "u/r", "a", "b""#, "cask_args", "brew", #"brew pin: true"#,
        #"mas "Xcode", id: x"#, #"mas "a", "b""#, #"cask_args "a", x: 1"#,
    ])
    func otherCodeIsNeverAnEntry(_ line: String) async throws {
        let document = try await document(line)
        #expect(document.entries.isEmpty)
        #expect(document.skipped == [BrewfileSkippedLine(line: 1, text: line, reason: .rubyCode)])
    }

    /// The entry is refused whether it comes first or last on the line.
    @Test(arguments: [
        #"brew "a"; system "x""#, #"system "x"; brew "a""#, "x do\nend; brew \"a\"", "brew \"a\",\nx: 1; x",
    ])
    func anEntryIsAloneOnItsLine(_ line: String) async throws {
        let document = try await document(line)
        #expect(document.entries.isEmpty)
        #expect(document.skipped.map(\.reason) == [.rubyCode, .rubyCode])
    }

    @Test func otherToolsAndCaskArgs() async throws {
        let document = try await document("mas \"Xcode\", id: 497799835\ncask_args appdir: \"~/A\", require_sha: true")
        #expect(document.entries.isEmpty)
        #expect(document.skipped.map(\.reason) == [.needsAnotherTool("mas"), .optionsOnly])
    }

    @Test(arguments: ["cargo", "flatpak", "go", "krew", "mas", "npm", "uv", "vscode", "winget"])
    func aLineForAnotherTool(_ keyword: String) async throws {
        #expect(try await document("\(keyword) \"x\"").skipped.map(\.reason) == [.needsAnotherTool(keyword)])
    }

    @Test(arguments: [#"brew "-x""#, #"brew "a/b""#, #"brew "a#b""#, #"cask "-x""#, #"tap "x""#, "brew \"a\rb\""])
    func badNamesAreSkipped(_ line: String) async throws {
        let document = try await document(line)
        #expect(document.entries.isEmpty)
        #expect(document.skipped.map(\.reason) == [.invalidName])
    }

    @Test func aLongLineIsCut() async throws {
        let line = "  foo " + String(repeating: "x", count: 200)
        let text = try #require(try await document(line).skipped.first?.text)
        #expect(text.count == 120)
        #expect(text.hasPrefix("foo x"))
        #expect(text.hasSuffix("x…"))
    }

    // MARK: Blocks, texts and comments

    /// `brew "after"` follows each of them.
    @Test(arguments: [
        "if OS.mac?\nbrew \"in\"\nend", "if OS.mac?\n# brew \"in\"\nend",
        "[1].each do |x|\nfoo\nbrew \"in\"\nend",
        "while x do\nbrew \"in\"\nend",
        "if a\nif b\nend\nbrew \"in\"\nend",
        "if a\nfoo if b\nbrew \"in\"\nend",
        "if a\nx = if b\n1\nend\nbrew \"in\"\nend",
        "if a\nfoo.end\nbrew \"in\"\nend", "if a\n$end\nbrew \"in\"\nend", "if a\n@end\nbrew \"in\"\nend",
        "if a\n@@end\nbrew \"in\"\nend",
        "[1].each { |x|\nfoo\nbrew \"in\"\n}",
        // One line per keyword that opens a block.
        "begin\nbrew \"in\"\nend", "case x\nwhen 1\nbrew \"in\"\nend", "class X\nbrew \"in\"\nend",
        "def x\nbrew \"in\"\nend", "for x in y\nbrew \"in\"\nend", "module X\nbrew \"in\"\nend",
        "unless x\nbrew \"in\"\nend", "until x\nbrew \"in\"\nend", "while x\nbrew \"in\"\nend",
        "for x in y do\nbrew \"in\"\nend", "until x do\nbrew \"in\"\nend",
        // Closed on its own line.
        "[\"a\", \"b\"].each do |x| brew x end", "if x then brew \"in\" end", "while x do foo end",
        "begin; foo; end while x",
        "if a\nif b then foo end\nbrew \"in\"\nend", "if a\nfoo x.end\nbrew \"in\"\nend",
    ])
    func aBlockHidesItsLinesOnly(_ block: String) async throws {
        let document = try await document(block + "\nbrew \"after\"")
        let lines = block.split(separator: "\n")
        #expect(document.entries == [entry(.formula, "after", line: lines.count + 1)])
    }

    @Test func aBlockIsOneLineOfTheList() async throws {
        let document = try await document(
            "if OS.mac?\n  brew \"in\"\n  foo\nend\n[1].each do |x|\nfoo\nend\nbrew \"b\"")
        #expect(document.entries == [entry(.formula, "b", line: 8)])
        #expect(
            document.skipped == [
                BrewfileSkippedLine(line: 1, text: "if OS.mac?", reason: .rubyCode),
                BrewfileSkippedLine(line: 5, text: "[1].each do |x|", reason: .rubyCode),
            ])
    }

    /// Code that looks as if `brew "in"` were a statement of its own.
    @Test(arguments: [
        "def foo(x) if y\nfoo\nend\nbrew \"in\"\nend", "def foo(\nx) if y\nfoo\nend\nbrew \"in\"\nend",
        "if:x\nfoo\nbrew \"in\"\nend",
        "while x; y.each do |z|\nfoo\nend\nbrew \"in\"\nend",
        "while foo(y.each do |z|\nfoo\nend)\nbrew \"in\"\nend",

        "def end\nfoo\nbrew \"in\"\nend", "if a\nalias end x\nbrew \"in\"\nend", "if a\nundef x, end\nbrew \"in\"\nend",
        "if a\nalias x\nend\nbrew \"in\"\nend", "if a\nundef x,\nend\nbrew \"in\"\nend",
        "if a\nFoo::end\nbrew \"in\"\nend", "if a\nfoo.\nend\nbrew \"in\"\nend",
        "if a\nundef end, end\nbrew \"in\"\nend",
        "if a\nfoo; if b\nfoo\nend\nbrew \"in\"\nend", "x = 1...if a\nfoo\nbrew \"in\"\nend",
        "if a\nFoo::\nend\nbrew \"in\"\nend",
        "def\nend\nfoo\nbrew \"in\"\nend",
        "x = 0x1or\nbrew \"in\"", "x = 1_0or\nbrew \"in\"", "x = 1e3or\nbrew \"in\"", "x = 1or\nbrew \"in\"",
        "x = $1or\nbrew \"in\"", "x = $-wor\nbrew \"in\"", "foo 1do |x|\nfoo\nbrew \"in\"\nend",
        "foo do undef end, end\nbrew \"in\"\nend", "if a\nundef x,\nend, end\nbrew \"in\"\nend",
        // Each `end` that starts a line is a name: `alias end end`, `undef x, end, end`.
        "begin\nalias end\nend\nbrew \"in\"\nend", "if a\nalias\nend\nend\nbrew \"in\"\nend",
        "if a\nundef x,\nend,\nend\nbrew \"in\"\nend", "if a\nundef\nend,\nend\nbrew \"in\"\nend",
        // `x:end` is `x :end`.
        "foo do x:end\nbrew \"in\"\nend", "foo do x.y:end\nbrew \"in\"\nend", "begin:end\nbrew \"in\"\nend",
        // This `def` is the name of a method: the next word still opens a block.
        "foo.def\nif x\nbrew \"in\"\nend", "foo.def # note\n\nclass X\nbrew \"in\"\nend",
        "foo.\ndef\nif x\nbrew \"in\"\nend", "def def\nif x\nfoo\nend\nbrew \"in\"\nend",
        "begin\nfoo::def\nundef x,\nend\nbrew \"in\"\nend",
        // `x ? 1:if y` is `x ? 1 : if y`.
        "x ? 1:if y\nbrew \"in\"\nend", "x ? 1 :while y\nbrew \"in\"\nend", "x?\"s\":begin\nbrew \"in\"\nend",
        "x ? :a:case y\nwhen 1\nbrew \"in\"\nend", "y = 1\nx ? y :if z\nbrew \"in\"\nend",
        // `-@` is the name of a method: `:-@or` is `:-@ or`.
        "x = :-@or\nbrew \"in\"", "x = :+@or\nbrew \"in\"", "x = :!@or\nbrew \"in\"", "x = :~@or\nbrew \"in\"",
        "foo :-@do |x|\nfoo\nbrew \"in\"\nend", "x = y.-@or\nbrew \"in\"",
        // Texts and regular expressions that end further than they seem.
        "x = \"#$\"\nbrew \"in\"\n\"", "x = \"\\C-\"\nbrew \"in\"\n\"", "x = ?\" ; y \"\nbrew 'in'\n\"",
        "x = a / (if b / c\nbrew \"in\"\nend)", "y = :+/(if b/c\nbrew \"in\"\nend)",
        "x ? 1:def end\nbrew \"in\"\nend", "x ? :+ :if y\nbrew \"in\"\nend", "x = ?€or\nbrew \"in\"",
        "def\nfoo(x) if y\nfoo\nend\nbrew \"in\"\nend",
        "brew \"in\"\n&& x", "brew \"in\" if OS.mac?\n.foo", "foo \\\nbrew \"in\"",
    ])
    func whatRubyPutsInAnotherStatementIsNeverAnEntry(_ text: String) async throws {
        #expect(!(try await names(text).contains("in")))
    }

    @Test func textsAndCommentsHideLines() async throws {
        #expect(try await names("brew \"a\"\n__END__\nbrew \"in\"\n\"") == ["a"])
        #expect(try await document("=begin\nbrew \"in\"\n=end\nbrew \"b\"").entries == [entry(.formula, "b", line: 4)])
        #expect(try await names("x = <<~EOS\nbrew \"in\"\nEOS\nbrew \"b\"") == ["b"])
        #expect(try await names("x = %w[\nbrew \"in\"\n]\nbrew \"b\"") == ["b"])
    }

    // MARK: Refusals

    @Test(
        arguments: [
            ("return unless OS.linux?", .earlyExit(line: 2)), ("exit", .earlyExit(line: 2)),
            ("x or exit! 1", .earlyExit(line: 2)), ("Process.exit", .earlyExit(line: 2)),
            ("abort \"x\"", .earlyExit(line: 2)), ("raise \"x\" if y", .earlyExit(line: 2)),
            ("fail \"x\"", .earlyExit(line: 2)), ("throw :x", .earlyExit(line: 2)), ("exec \"x\"", .earlyExit(line: 2)),
            ("x ? 1:exit", .earlyExit(line: 2)), ("x = \"#{exit}\"", .earlyExit(line: 2)),
            ("def x\nreturn\nend\nexit", .earlyExit(line: 3)),
            ("foo\n.bar\n.exit", .earlyExit(line: 4)), ("raise x,\nexit", .earlyExit(line: 2)),
            ("if x", .invalidRuby(line: 2)), ("x = \"b", .invalidRuby(line: 3)),
            ("x = )", .invalidRuby(line: 2)), ("brew \"b\",, x: 1\nx = )", .invalidRuby(line: 2)),
        ] as [(String, BrewfileRefusal)])
    func theFileIsRefused(_ code: String, _ refusal: BrewfileRefusal) async throws {
        await #expect(throws: refusal) { try await document("brew \"first\"\n\(code)\nbrew \"last\"") }
    }

    @Test func tooManyStatementsAreRefused() async throws {
        let line = "brew \"a\"\n"
        #expect(try await document(String(repeating: line, count: 2_000)).entries.count == 2_000)
        await #expect(throws: BrewfileRefusal.tooManyEntries) {
            try await document(String(repeating: line, count: 2_001))
        }
    }

    @Test func anotherEncodingIsRefused() async throws {
        await #expect(throws: BrewfileRefusal.notUTF8) { try await document("# encoding: shift_jis\nbrew \"a\"") }
        #expect(try await names("# encoding: utf-8\nbrew \"a\"") == ["a"])
        #expect(try await names("# encoding: us-ascii\nbrew \"a\"") == ["a"])
    }
}
