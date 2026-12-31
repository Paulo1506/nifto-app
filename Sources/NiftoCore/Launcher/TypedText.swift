// SPDX-License-Identifier: GPL-3.0-or-later

/// From the best to the worst.
enum MatchQuality: Int {
    case exactAlias
    case exactName
    case startOfName
    case startsOfWords
    case initials
    case contains
}

struct TypedText {
    private let scalars: [Unicode.Scalar]
    private let wordsLongestFirst: [ArraySlice<Unicode.Scalar>]
    private let characters: [[Unicode.Scalar]]

    /// Nil when nothing is left to compare: an empty text would start every name.
    init?(_ typed: String) {
        scalars = SearchText(typed).scalars
        guard !scalars.isEmpty else { return nil }
        wordsLongestFirst = scalars.split(separator: " ").sorted { $0.count > $1.count }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars)
        characters = String(text).map { Array($0.unicodeScalars) }
    }

    func quality(names: [SearchText], aliases: [SearchText]) -> MatchQuality? {
        if aliases.contains(where: { $0.scalars == scalars }) { return .exactAlias }
        return names.compactMap(quality(in:)).min { $0.rawValue < $1.rawValue }
    }

    private func quality(in name: SearchText) -> MatchQuality? {
        if name.scalars == scalars { return .exactName }
        if name.scalars.starts(with: scalars) { return .startOfName }
        if startsWords(of: name) { return .startsOfWords }
        if isInitials(of: name) { return .initials }
        return isInside(name) ? .contains : nil
    }

    /// The longest words choose first: a shorter one that starts the same way has at least the same places.
    private func startsWords(of name: SearchText) -> Bool {
        var free = name.wordStarts
        for word in wordsLongestFirst {
            guard let place = free.firstIndex(where: { name.scalars[$0...].starts(with: word) }) else { return false }
            free.remove(at: place)
        }
        return true
    }

    private func isInitials(of name: SearchText) -> Bool {
        characters.count <= name.wordStarts.count
            && zip(characters, name.wordStarts).allSatisfy { character, start in
                name.scalars[start...].starts(with: character)
            }
    }

    /// Not `contains`: it prepares the text again for each name, a second for a long pasted text.
    private func isInside(_ name: SearchText) -> Bool {
        guard scalars.count <= name.scalars.count else { return false }
        return (0...name.scalars.count - scalars.count).contains { name.scalars[$0...].starts(with: scalars) }
    }
}
