// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

/// With Homebrew's own Ruby: without Homebrew, these tests fail.
@Suite("Brewfile lines left out", .timeLimit(.minutes(2)))
struct BrewfileLeftOutTextTests {
    private func document(_ text: String) async throws -> BrewfileDocument {
        try await BrewfileReader(ruby: HomebrewRuby.url.value).read(Data(text.utf8), host: .current)
    }

    private func importPlan(_ document: BrewfileDocument) -> BrewfileImportPlan {
        BrewfileImportPlan(
            document: document, installed: [], addedSources: [], facts: [:], notFound: [], refused: [:],
            appExists: { _ in false })
    }

    private static let linesWithASecret: [(line: String, shown: String)] = [
        // Ruby, or a keyword Homebrew does not have: the first word.
        (#"system "curl -H 'Authorization: SECRET' x""#, "system"),
        (#"foo "SECRET""#, "foo"),
        (#"TOKEN = "SECRET""#, "TOKEN"),
        ("TOKEN=SECRET", "TOKEN"),
        (#"ENV["TOKEN"]="SECRET""#, "ENV"),
        ("foo.SECRET", "foo"),
        (#""SECRET".foo"#, ""),
        ("`SECRET`", ""),
        // What is not the first text.
        (#"tap "a/b", "https://u:SECRET@h/" + x"#, "tap"),
        (#"tap "a/b", "https://u:SECRET@h/", "x""#, #"tap "a/b""#),
        (#"mas "X", id: 1, note: "SECRET""#, #"mas "X""#),
        (#"brew "a" if ENV["SECRET"]"#, #"brew "a""#),
        // An address.
        (#"go "https://u:SECRET@h/x""#, "go"),
        (#"go "https://hooks.example.com/services/SECRET""#, "go"),
        ("go \"https://h/x#access_token=SECRET\"", "go"),
        (#"brew "h/x?token=SECRET""#, "brew"),
        (#"brew "ssh://SECRET@h/x""#, "brew"),
        (#"brew "git:SECRET@host:x""#, "brew"),
        (#"npm "//registry.npmjs.org/:_authToken=SECRET""#, "npm"),
        // Before a host.
        (#"go "SECRET@github.com/acme/x""#, "go"),
        (#"go "SECRET@github.com""#, "go"),
        (#"go "SECRET@10.0.0.1""#, "go"),
        (#"go "SECRET@github.com:acme/x.git""#, "go"),
        (#"brew "a@b u:SECRET@h""#, "brew"),
        (#"brew "u%3ASECRET@h/x""#, "brew"),
        // An option, a header.
        (#"uv "x --token=SECRET""#, "uv"),
        (#"uv "x --token SECRET""#, "uv"),
        (#"uv "x -p SECRET""#, "uv"),
        (#"uv "--token SECRET""#, "uv"),
        (#"mas "Authorization: Bearer SECRET""#, "mas"),
        // Signs that only look like those of a keyboard.
        (#"brew "u：SECRET""#, "brew"),
        ("brew \"SECRET@\u{301}h\"", "brew"),
    ]

    @Test(arguments: linesWithASecret)
    func aSecretIsNotKept(_ line: String, _ shown: String) async throws {
        let document = try await document(line)
        #expect(document.skipped.map(\.text) == [shown])

        let plan = importPlan(document)
        #expect(plan.leftOut.map(\.subject) == [.statement(shown)])
        var everything = ""
        dump(plan, to: &everything)
        #expect(!everything.contains("SECRET"))
    }

    @Test(arguments: [
        ("", "@", "@"),
        ("x", " +-./@_", " +-./_"),
        ("x u", " +-./@_", " +-./_"),
        ("x u ", "", ""),
        ("h/u", " +-./@_", " +-./_"),
        ("h/u/", "", ""),
        ("h/u@latest", "", ""),
        ("x@1", ".", ""),
    ])
    func onlyTheseSignsAreShown(after start: String, beforeDigits: String, beforeLetters: String) async throws {
        #expect(try await signsShown(between: start, and: "98765") == beforeDigits)
        for letters in ["SECRET", "secret", "SECRET/x"] {
            #expect(try await signsShown(between: start, and: letters) == beforeLetters)
        }
    }

    private func signsShown(between start: String, and end: String) async throws -> String {
        let keyboard = (0x20...0x7E).map { Character(UnicodeScalar(UInt8($0))) }
        let signs = ["\t", "\n"] + keyboard.filter { !$0.isLetter && !$0.isNumber }
        let lines = signs.map { sign in
            let quote = sign == "'" ? "\"" : "'"
            return "mas \(quote)\(start)\(sign)\(end)\(quote)"
        }
        let skipped = try await document(lines.joined(separator: "\n")).skipped
        try #require(skipped.count == signs.count)
        return String(zip(signs, skipped).filter { $1.text.contains(end) }.map(\.0))
    }

    @Test(arguments: ["tap", "brew", "cask", "cask_args"] + BrewfileParser.otherToolKeywords)
    func noKeywordShowsATextThatIsNotAName(_ keyword: String) async throws {
        let document = try await document("\(keyword) \"u:SECRET@h/x\"")
        #expect(document.skipped.map(\.text) == [keyword])
    }

    @Test func aTextThatEndsOnTheLineIsNotItsFirstWord() async throws {
        let document = try await document("x = \"\nSECRET\"; foo 1")
        #expect(document.skipped.map(\.text) == ["x", "foo"])
    }

    @Test(arguments: [
        (#"mas "Xcode", id: 1"#, #"mas "Xcode""#),
        (#"mas "Café Pro 2""#, #"mas "Café Pro 2""#),
        (#"npm "@acme/x@1.0.2""#, #"npm "@acme/x@1.0.2""#),
        (#"go "github.com/acme/x_y/v2@latest""#, #"go "github.com/acme/x_y/v2@latest""#),
        (#"cask_args appdir: "~/A""#, "cask_args"),
        ("état = 1", "état"),
    ])
    func aLineLeftOutShowsWhereItStarts(_ line: String, _ shown: String) async throws {
        let document = try await document(String(repeating: "\n", count: 11) + line)
        #expect(document.skipped.map(\.line) == [12])
        #expect(document.skipped.map(\.text) == [shown])
    }

    private static let longText = String(repeating: "x", count: 130)

    @Test(arguments: ["foo\(longText)", "mas \"\(longText)\""])
    func aLongTextIsCut(_ line: String) async throws {
        let text = try #require(try await document(line).skipped.first?.text)
        #expect(text.count == 120)
        #expect(text.hasSuffix("x…"))
    }

    @Test func linesAreTheStatementsRead() async throws {
        let document = try await document("brew \"a\"\n# note\n\ncask \"b\"\nsystem \"x\"")
        let plan = importPlan(document)
        #expect(plan.packageCount == 2)
        #expect(plan.lineCount == 3)
    }
}
