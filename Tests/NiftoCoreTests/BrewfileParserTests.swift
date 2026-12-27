// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

/// Without Ruby. What Ruby answers is in `BrewfileReaderTests`.
@Suite("Brewfile parser")
struct BrewfileParserTests {

    @Test func sizeAndEncodingAreCheckedBeforeRubyStarts() {
        let limit = 1_048_576
        #expect(throws: Never.self) { try BrewfileParser.check(Data(repeating: UInt8(ascii: "#"), count: limit)) }
        #expect(throws: BrewfileRefusal.tooLarge) {
            try BrewfileParser.check(Data(repeating: UInt8(ascii: "#"), count: limit + 1))
        }
        #expect(throws: BrewfileRefusal.notUTF8) { try BrewfileParser.check(Data([0xFF, 0xFE])) }
    }

    @Test func rubyIsWhereBrewConfigSays() {
        let config = """
            HOMEBREW_PREFIX: /opt/homebrew
            Homebrew Ruby: 4.0.10 => /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.10/bin/ruby
            CPU: 12-core 64-bit arm
            """
        #expect(
            BrewParser.homebrewRuby(fromConfig: config)?.path
                == "/opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.10/bin/ruby")
        #expect(BrewParser.homebrewRuby(fromConfig: "Homebrew Ruby: N/A") == nil)
        #expect(BrewParser.homebrewRuby(fromConfig: "Other Ruby: 3.4 => /usr/bin/ruby") == nil)
    }

    @Test(arguments: [0, 3])
    func aLineOutsideTheFileHasNoText(_ line: Int) throws {
        let syntax = BrewfileSyntax.statements(list: [BrewfileStatement(line: line, call: nil)])
        let document = try BrewfileParser.document(from: syntax, of: Data("a\nb".utf8), host: .current)
        #expect(document.skipped == [BrewfileSkippedLine(line: line, text: "", reason: .rubyCode)])
    }

    @Test func otherToolKeywordCount() {
        #expect(BrewfileParser.otherToolKeywords.count == 10)
    }
}
