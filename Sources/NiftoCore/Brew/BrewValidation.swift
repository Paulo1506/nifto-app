// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Checks user input before it is passed to brew as an argument.
///
/// Arguments are never run through a shell, but a value starting with "-"
/// would still be read by brew as an option, so it is refused.
public enum BrewValidation {

    /// ASCII only: `CharacterSet.alphanumerics` would also accept "ü", "é", etc.
    private static let allowedNameCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@+._/-"
    )

    /// A package name, alone (`wget`) or with its tap (`user/tap/name`).
    public static func isValidPackageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, !name.hasPrefix("-") else { return false }
        // brew may read "./x", "../x", "x.rb" or "x.json" as a local file instead of a package name.
        guard !name.hasPrefix("."), !name.contains(".."), !name.hasSuffix(".rb"), !name.hasSuffix(".json") else {
            return false
        }
        // Exactly one or three non-empty parts: rules out paths such as "/opt/x".
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        return name.unicodeScalars.allSatisfy(allowedNameCharacters.contains)
    }

    /// A search query: package-name characters plus spaces, at least 2 characters.
    public static func isValidSearchQuery(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.count <= 100, !trimmed.hasPrefix("-") else { return false }
        let allowed = allowedNameCharacters.union(.whitespaces)
        return trimmed.unicodeScalars.allSatisfy(allowed.contains)
    }
}

/// A known cause of failure, recognized from brew's error output,
/// so the app can explain it instead of showing raw text only.
public enum BrewFailureHint: Sendable, Equatable {
    /// The package needs `sudo` (some casks); brew cannot ask for a password without a terminal.
    case needsAdministratorPassword
    /// Other installed packages depend on it.
    case requiredByOtherPackages
    /// No package with this name.
    case notFound

    public static func detect(in errorOutput: String) -> Self? {
        let text = errorOutput.lowercased()
        if text.contains("a terminal is required") || text.contains("sudo:") || text.contains("password is required") {
            return .needsAdministratorPassword
        }
        if text.contains("because it is required by") {
            return .requiredByOtherPackages
        }
        if text.contains("no available formula") || text.contains("no formulae or casks found")
            || text.contains("cask unavailable")
        {
            return .notFound
        }
        return nil
    }
}
