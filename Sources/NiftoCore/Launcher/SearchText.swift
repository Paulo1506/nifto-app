// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A name, an alias or a typed text, in the one form in which they are all compared.
struct SearchText: Sendable {
    private(set) var scalars: [Unicode.Scalar] = []
    private(set) var wordStarts: [Int] = []

    init(_ written: String) {
        for piece in Self.cutIntoWords(Self.withoutInvisibles(written)) {
            if let first = piece.first, first.isLetterOrNumber { wordStarts.append(scalars.count) }
            for scalar in Self.compared(piece) {
                if !scalar.properties.isWhitespace {
                    scalars.append(scalar)
                } else if let last = scalars.last, last != " " {
                    scalars.append(" ")
                }
            }
        }
        if scalars.last == " " { scalars.removeLast() }
    }

    private static func withoutInvisibles(_ written: String) -> String {
        var visible = String.UnicodeScalarView()
        visible.append(contentsOf: written.unicodeScalars.lazy.filter { !$0.properties.isDefaultIgnorableCodePoint })
        return String(visible)
    }

    private static func cutIntoWords(_ name: String) -> [Substring] {
        var pieces: [Substring] = []
        var start = name.startIndex
        var previous: Character?
        for index in name.indices {
            let character = name[index]
            if let previous, character.startsWord(after: previous) {
                pieces.append(name[start..<index])
                start = index
            }
            previous = character
        }
        pieces.append(name[start...])
        return pieces
    }

    private static func compared(_ piece: Substring) -> [Unicode.Scalar] {
        // Decomposed first: folding leaves a sign written with its mark in one code point ("∄") as it is.
        let folded = piece.decomposedStringWithCanonicalMapping.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var compared: [Unicode.Scalar] = []
        for scalar in folded.unicodeScalars {
            switch scalar {
            case "-", "\u{2010}", "\u{2011}", "'", "\u{2019}": continue
            case "œ": compared.append(contentsOf: "oe".unicodeScalars)
            case "æ": compared.append(contentsOf: "ae".unicodeScalars)
            // Folding leaves these two half-width marks after their letter.
            case "\u{FF9E}": compared.append("\u{3099}")
            case "\u{FF9F}": compared.append("\u{309A}")
            default: compared.append(scalar)
            }
        }
        return compared
    }
}

extension Character {
    fileprivate var isLetterOrNumber: Bool { isLetter || isNumber }

    fileprivate func startsWord(after previous: Character) -> Bool {
        isLetterOrNumber && (!previous.isLetterOrNumber || (previous.isLowercase && isUppercase))
    }
}
