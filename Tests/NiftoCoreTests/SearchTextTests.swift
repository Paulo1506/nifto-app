// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("SearchText")
struct SearchTextTests {

    private func wordStarts(_ name: String) -> [String] {
        let text = SearchText(name)
        return text.wordStarts.map { start in
            var view = String.UnicodeScalarView()
            view.append(contentsOf: text.scalars[start...].prefix { $0 != " " })
            return String(view)
        }
    }

    @Test(arguments: [
        ("SAFARI", "safari"),
        ("Réglages", "reglages"),
        ("ＷｉＦｉ", "wifi"),
        ("Cœur", "coeur"),
        ("Œuvre", "oeuvre"),
        ("Æon", "aeon"),
        ("Łódź", "łodz"),
        ("Wi-Fi", "wifi"),
        ("Wi\u{2010}Fi", "wifi"),
        ("Wi\u{2011}Fi", "wifi"),
        ("L'eau", "leau"),
        ("L\u{2019}eau", "leau"),
        ("C++ (Beta)", "c++ (beta)"),
        ("  a \t b\u{A0}\u{3000}c \n", "a b c"),
        ("a - b", "a b"),
        ("\u{200E}Whats\u{200B}App", "whatsapp"),
        ("系统设置", "系统设置"),
    ])
    func comparesWithoutWhatIsIgnored(_ written: String, _ expected: String) {
        #expect(SearchText(written).scalars == Array(expected.decomposedStringWithCanonicalMapping.unicodeScalars))
    }

    @Test(arguments: [
        ("\u{30AC}", "\u{30AB}\u{3099}"),
        ("\u{FF76}\u{FF9E}", "\u{30AC}"),  // half-width
        ("\u{FF8A}\u{FF9F}", "\u{30D1}"),  // half-width, the other mark
        ("\u{D55C}", "\u{1112}\u{1161}\u{11AB}"),
        ("\u{2204}", "\u{2203}\u{338}"),  // a sign that has a mark
    ])
    func oneCharacterIsTheSameHoweverItIsWritten(_ first: String, _ second: String) {
        #expect(!SearchText(first).scalars.isEmpty)
        #expect(SearchText(first).scalars == SearchText(second).scalars)
    }

    @Test(arguments: [
        ("TextEdit", ["textedit", "edit"]),
        ("Wi-Fi", ["wifi", "fi"]),
        ("1Password", ["1password"]),
        ("1Password 8", ["1password", "8"]),
        ("Final Cut Pro (Trial)", ["final", "cut", "pro", "trial)"]),
        ("VSCode", ["vscode"]),
        ("Réglages de l’économiseur", ["reglages", "de", "leconomiseur", "economiseur"]),
        ("CaféÉclair", ["cafeeclair", "eclair"]),
        ("Text\u{200E}Edit", ["textedit", "edit"]),
        (".NET", ["net"]),
        ("a_b", ["a_b", "b"]),
        ("系统设置", ["系统设置"]),
    ])
    func findsWhereWordsStart(_ name: String, _ expected: [String]) {
        #expect(wordStarts(name) == expected)
    }
}
