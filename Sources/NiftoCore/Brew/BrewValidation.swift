// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// No shell is used, but brew would still read a value that starts with "-" as an option (Homebrew 7.0.21).
public enum BrewValidation {

    /// ASCII only: `CharacterSet.alphanumerics` would also accept "ü", "é", etc.
    private static let allowedNameCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@+._/-"
    )

    public static func isValidPackageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, !name.hasPrefix("-") else { return false }
        // brew may read "./x", "../x", "x.rb" or "x.json" as a local file instead of a package name
        // (Homebrew 7.0.21).
        guard !name.hasPrefix("."), !name.contains(".."), !name.hasSuffix(".rb"), !name.hasSuffix(".json") else {
            return false
        }
        // One or three parts: rules out paths such as "/opt/x".
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        return name.unicodeScalars.allSatisfy(allowedNameCharacters.contains)
    }

    public static func isValidSearchQuery(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.count <= 100, !trimmed.hasPrefix("-") else { return false }
        let allowed = allowedNameCharacters.union(.whitespaces)
        return trimmed.unicodeScalars.allSatisfy(allowed.contains)
    }
}

public enum BrewFailureHint: Sendable, Equatable {
    case needsAdministratorPassword
    case requiredByOtherPackages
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
