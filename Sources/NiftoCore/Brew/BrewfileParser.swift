// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A Brewfile is Ruby, and brew runs it (`bundle/dsl.rb:67`, Homebrew 7.0.22): `system "x"` in it is a command.
/// Nifto never runs it.
enum BrewfileParser {
    private static let maxBytes = 1_048_576
    private static let maxStatements = 2_000
    private static let maxTextLength = 120

    /// The keywords of brew's 9 extensions (the `type` of each file of `bundle/extensions`, Homebrew 7.0.22), and
    /// "whalebrew", which brew no longer has: a file with it fails in brew.
    static let otherToolKeywords = [
        "cargo", "flatpak", "go", "krew", "mas", "npm", "uv", "vscode", "winget", "whalebrew",
    ]

    private static let keywords = ["tap", "brew", "cask", "cask_args"] + otherToolKeywords

    static func check(_ data: Data) throws(BrewfileRefusal) {
        guard data.count <= maxBytes else { throw .tooLarge }
        guard String(validating: data, as: UTF8.self) != nil else { throw .notUTF8 }
    }

    static func document(
        from syntax: BrewfileSyntax, host: BrewfileHost
    ) throws(BrewfileRefusal) -> BrewfileDocument {
        let statements: [BrewfileStatement]
        switch syntax {
        case .otherEncoding: throw .notUTF8
        case .invalidRuby(let line): throw .invalidRuby(line: line)
        case .earlyExit(let line): throw .earlyExit(line: line)
        case .statements(let list): statements = list
        }
        guard statements.count <= maxStatements else { throw .tooManyEntries }

        var entries: [BrewfileEntry] = []
        var skipped: [BrewfileSkippedLine] = []
        for statement in statements {
            switch read(statement, host: host) {
            case .entry(let entry):
                entries.append(entry)
            case .skipped(let reason):
                skipped.append(
                    BrewfileSkippedLine(line: statement.line, text: shareableText(of: statement), reason: reason))
            }
        }
        return BrewfileDocument(entries: entries, skipped: skipped)
    }

    // MARK: What is shown of a line left out

    /// Never the line itself: a token can be anywhere in it.
    private static func shareableText(of statement: BrewfileStatement) -> String {
        guard let call = statement.call, keywords.contains(call.name) else {
            return shortened(statement.firstWord ?? "")
        }
        guard let text = call.texts.first, isName(text) else { return call.name }
        return shortened("\(call.name) \"\(text)\"")
    }

    /// Only the form recognised here is shown: a list of what a secret looks like always misses one.
    private static func isName(_ text: String) -> Bool {
        let name =
            #/@?[\p{L}\p{N}][\p{L}\p{N}._+\-]*([ \/][\p{L}\p{N}][\p{L}\p{N}._+\-]*)*(@(latest|[0-9]+(\.[0-9]+){0,2}))?/#
        return text.wholeMatch(of: name) != nil
    }

    private static func shortened(_ text: String) -> String {
        text.count > maxTextLength ? text.prefix(maxTextLength - 1) + "…" : text
    }

    // MARK: Statements

    private enum Reading {
        case entry(BrewfileEntry)
        case skipped(BrewfileSkippedLine.Reason)
    }

    private static func read(_ statement: BrewfileStatement, host: BrewfileHost) -> Reading {
        guard let call = statement.call else { return .skipped(.rubyCode) }
        switch call.name {
        case "tap": return package(.tap, call, line: statement.line, host: host)
        case "brew": return package(.formula, call, line: statement.line, host: host)
        case "cask": return package(.cask, call, line: statement.line, host: host)
        case "cask_args":
            guard call.texts.isEmpty else { return .skipped(.rubyCode) }
            return .skipped(reason(from: call.condition, host: host) ?? .optionsOnly)
        case let keyword where otherToolKeywords.contains(keyword):
            guard call.texts.count == 1 else { return .skipped(.rubyCode) }
            return .skipped(reason(from: call.condition, host: host) ?? .needsAnotherTool(keyword))
        default: return .skipped(.rubyCode)
        }
    }

    private static func package(
        _ kind: BrewfileEntry.Kind, _ call: BrewfileStatement.Call, line: Int, host: BrewfileHost
    ) -> Reading {
        // Only `tap` takes a second text (`bundle/dsl.rb:100`, Homebrew 7.0.22).
        guard let name = call.texts.first, call.texts.count <= (kind == .tap ? 2 : 1) else {
            return .skipped(.rubyCode)
        }
        if let reason = reason(from: call.condition, host: host) { return .skipped(reason) }
        let isValid = kind == .tap ? BrewTapName.isValid(name) : BrewValidation.isValidPackageName(name)
        guard isValid else { return .skipped(.invalidName) }
        return .entry(
            BrewfileEntry(
                kind: kind, name: name, line: line,
                remote: call.texts.dropFirst().first,
                // Ruby keeps the last value of an option written twice.
                pin: call.options.last { $0.key == "pin" }?.isTrue ?? false,
                optionsLeftOut: call.options.filter { $0.key != "pin" || !$0.isTrue }.map(\.key)))
    }

    private static func reason(
        from condition: BrewfileStatement.Condition?, host: BrewfileHost
    ) -> BrewfileSkippedLine.Reason? {
        guard let condition else { return nil }
        guard let isMet = isMet(condition.test, host: host) else { return .rubyCode }
        return isMet == condition.isUnless ? .notForThisMac : nil
    }

    private static func isMet(_ test: String, host: BrewfileHost) -> Bool? {
        switch test {
        case "OS.mac?": true
        case "OS.linux?": false
        case "Hardware::CPU.arm?": host.architecture == .arm
        case "Hardware::CPU.intel?": host.architecture == .intel
        default: nil
        }
    }
}
