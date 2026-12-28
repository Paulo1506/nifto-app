// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum LayoutNameProblem: Equatable, Sendable {
    case empty
    case tooLong
    case hasNewline
    case alreadyUsed
}

public enum LayoutNames {
    private static let maximumLength = 40

    /// One way to write an accented letter, whatever the keyboard or the app it was pasted from.
    public static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    public static func problem(_ name: String, existing: [String], renaming: String?) -> LayoutNameProblem? {
        let name = clean(name)
        if name.isEmpty { return .empty }
        if name.contains(where: \.isNewline) { return .hasNewline }
        if name.count > maximumLength { return .tooLong }
        if let renaming, isSame(name, renaming) { return nil }
        return existing.contains { isSame(name, $0) } ? .alreadyUsed : nil
    }

    /// Case is ignored, accents are not. Not the localized comparison: two names accepted in one
    /// language could become the same after a change of language.
    private static func isSame(_ first: String, _ second: String) -> Bool {
        first.compare(second, options: .caseInsensitive) == .orderedSame
    }
}
