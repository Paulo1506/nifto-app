// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Why a layout cannot have a name.
public enum LayoutNameProblem: Equatable, Sendable {
    case empty
    case tooLong
    case hasNewline
    case alreadyUsed
}

/// The rules for the name of a saved layout.
public enum LayoutNames {
    private static let maximumLength = 40

    /// The name to store: no space or newline at the ends, and one way to write an accented letter
    /// (Unicode NFC), whatever the keyboard or the app it was pasted from.
    public static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    /// What is wrong with `name` once cleaned, or `nil`.
    /// - Parameters:
    ///   - existing: the names of every layout.
    ///   - renaming: the current name of the layout being renamed, which it can keep or write in another case.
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
