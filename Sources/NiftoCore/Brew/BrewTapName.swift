// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Lines of brew's code cited here (under `Library/Homebrew`) are those of Homebrew 7.0.21.
public enum BrewTapName {

    /// ASCII only: `CharacterSet.alphanumerics` would also accept "ü", "é", etc.
    private static let allowedPartCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."
    )

    public static func isValid(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        // Checked without the prefix brew drops: "x/homebrew-" would become "x/".
        return parts.count == 2 && isValidPart(parts[0]) && isValidPart(withoutPrefix(parts[1]))
    }

    private static func isValidPart(_ part: Substring) -> Bool {
        guard (1...100).contains(part.count) else { return false }
        // A leading "-" would be read by brew as an option; `brew trust` reads a name starting with "." as a
        // local path (`trust.rb:330`, `tap.rb:145`), and brew refuses "." and ".." parts (`tap.rb:67-70`).
        guard !part.hasPrefix("-"), !part.hasPrefix("."), !part.contains("..") else { return false }
        return part.unicodeScalars.allSatisfy(allowedPartCharacters.contains)
    }

    public static func canonical(_ name: String) -> String {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return name.lowercased() }
        return "\(parts[0])/\(withoutPrefix(parts[1]))".lowercased()
    }

    /// One prefix at most, matching case, as brew does (`tap_constants.rb:44`, `tap.rb:74`).
    private static func withoutPrefix(_ repo: Substring) -> Substring {
        let prefix = ["homebrew-", "linuxbrew-"].first { repo.hasPrefix($0) }
        return repo.dropFirst(prefix?.count ?? 0)
    }

    public static func tap(ofPackage name: String) -> String? {
        guard BrewValidation.isValidPackageName(name) else { return nil }
        let parts = name.split(separator: "/")
        guard parts.count == 3 else { return nil }
        let tap = "\(parts[0])/\(parts[1])"
        return isValid(tap) ? tap : nil
    }

    // MARK: Addresses

    // Lowercase: git 2.54 fails on "SSH://".
    private static let remoteSchemes: Set<String> = ["https", "ssh", "file"]
    private static let maxRemoteLength = 2_000

    /// No credentials: brew keeps the address in the source's git config (`tap.rb:790`, `tap.rb:910`) and prints it
    /// (`tap.rb:1270`, `bundle/tap.rb:91-99`).
    public static func isValidRemote(_ address: String) -> Bool {
        // Unicode scalars, not characters: an accent after "@" or "-" makes one `Character` with it, which
        // is no longer equal to "@" or "-".
        let scalars = address.unicodeScalars[...]
        // A leading "-" would be an option for brew.
        guard scalars.count <= maxRemoteLength, scalars.first != "-", isPlainText(scalars) else { return false }
        guard !hasCredentials(address), !hasQuery(address) else { return false }
        guard let separator = address.range(of: "://", options: .literal) else { return isValidScpAddress(scalars) }

        let scheme = String(scalars[..<separator.lowerBound])
        guard remoteSchemes.contains(scheme) else { return false }
        let rest = scalars[separator.upperBound...]
        let authority = rest.prefix { $0 != "/" }
        let path = rest.dropFirst(authority.count)
        guard authority.allSatisfy(\.isASCII) else { return false }
        guard !hasDashPart(authority) else { return false }
        return scheme == "file" ? path.count > 1 : hasHost(authority)
    }

    /// In https:// and file://, a token is often written alone before the "@". An ssh address needs its user, which is
    /// no secret.
    public static func hasCredentials(_ address: String) -> Bool {
        // Unicode scalars: with an accent after it, "@" is another `Character`.
        let scalars = address.unicodeScalars[...]
        guard let separator = address.range(of: "://", options: .literal) else {
            // The first "@" ends the user, a later one is in the path.
            let start = scalars.prefix { $0 != "/" }
            guard let at = start.firstIndex(of: "@") else { return false }
            // git reads "git:p@host:x" as a path on a host "git", but who types it means a password.
            return start[..<at].contains(":")
        }
        let authority = scalars[separator.upperBound...].prefix { $0 != "/" }
        switch String(scalars[..<separator.lowerBound]) {
        case "https", "file": return authority.contains("@")
        case "ssh": return hasPassword(authority)
        default: return false
        }
    }

    /// git adds its own path after the "?", fails, and shows the address with its token in the error (run with git
    /// 2.54). Elsewhere than in https://, "?" is a character of the path.
    public static func hasQuery(_ address: String) -> Bool {
        address.hasPrefix("https://") && address.unicodeScalars.contains("?")
    }

    /// A combining mark needs its letter: after "/", "@" or "-", it makes another `Character` with it.
    private static func isPlainText(_ text: Substring.UnicodeScalarView) -> Bool {
        let refused = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        var canTakeMark = false
        for scalar in text {
            if refused.contains(scalar) { return false }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                guard canTakeMark else { return false }
            default:
                canTakeMark = !scalar.isASCII || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
            }
        }
        return true
    }

    /// The "user@" part is required: brew's own test (`tap.rb:145`) would also take "javascript:x" for a host and a
    /// path.
    private static func isValidScpAddress(_ address: Substring.UnicodeScalarView) -> Bool {
        guard let at = address.firstIndex(of: "@") else { return false }
        let user = address[..<at]
        let rest = address[address.index(after: at)...]
        guard let colon = rest.firstIndex(of: ":") else { return false }
        let host = rest[..<colon]
        let path = rest[rest.index(after: colon)...]
        guard user.allSatisfy(\.isASCII), host.allSatisfy(\.isASCII) else { return false }
        guard !user.isEmpty, !user.contains("/") else { return false }
        // git 2.54 blocks a host that starts with "-", but not after "user@": it hands ssh "git@-oFoo=x" as it is.
        guard !host.isEmpty, !host.contains("/"), !host.contains("@"), host.first != "-" else { return false }
        return !path.isEmpty && path.first != "-"
    }

    private static func hasPassword(_ authority: Substring.UnicodeScalarView) -> Bool {
        guard let at = authority.lastIndex(of: "@") else { return false }
        return authority[..<at].contains(":")
    }

    private static func hasHost(_ authority: Substring.UnicodeScalarView) -> Bool {
        !hostAndPort(authority).prefix { $0 != ":" }.isEmpty
    }

    /// git 2.54 blocks "ssh://-oProxyCommand=x/a", but hands ssh a host written after "user@" as it is.
    private static func hasDashPart(_ authority: Substring.UnicodeScalarView) -> Bool {
        authority.first == "-" || hostAndPort(authority).first == "-"
    }

    private static func hostAndPort(_ authority: Substring.UnicodeScalarView) -> Substring.UnicodeScalarView {
        authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
    }

    /// A token is often written alone before the "@", or after a "?". With ssh://, only the password goes: the user is
    /// needed, and is no secret.
    public static func withoutCredentials(_ address: String) -> String {
        guard let separator = address.range(of: "://", options: .literal) else { return address }
        let rest = address.unicodeScalars[separator.upperBound...]
        // The "@" first: a password may hold a "?".
        let at = rest.prefix { $0 != "/" }.lastIndex(of: "@")
        let isSSH = address[..<separator.lowerBound].lowercased() == "ssh"
        let user = isSSH ? String(rest[..<(at ?? rest.startIndex)].prefix { $0 != ":" }) : ""
        let host = String(rest[(at.map(rest.index(after:)) ?? rest.startIndex)...].prefix { $0 != "?" })
        return address[..<separator.upperBound] + (user.isEmpty ? host : "\(user)@\(host)")
    }

    // MARK: Homebrew's own sources

    /// "homebrew" or "linuxbrew" with "core" or "homebrew" is the core source (`tap.rb:76-77`).
    public static func isCoreTap(_ name: String) -> Bool {
        let parts = canonical(name).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let (user, repo) = (parts[0], parts[1])
        if ["homebrew", "linuxbrew"].contains(user) && ["core", "homebrew"].contains(repo) { return true }
        return user == "homebrew" && repo == "cask"
    }

    /// Official sources brew no longer provides: `brew tap` stops on each with "was deprecated" (`tap.rb:711-712`).
    /// The 30 names of `DEPRECATED_OFFICIAL_TAPS` (`official_taps.rb:4-35`), each as "homebrew/<name>".
    public static let retiredOfficial: Set<String> = Set(
        [
            "aliases", "apache", "binary", "bundle", "cask-drivers", "cask-eid", "cask-fonts", "cask-versions",
            "command-not-found", "completions", "devel-only", "dupes", "emacs", "formula-analytics", "fuse", "games",
            "gui", "head-only", "linux-fonts", "livecheck", "nginx", "php", "portable-ruby", "python", "science",
            "services", "test-bot", "tex", "versions", "x11",
        ].map { "homebrew/\($0)" })

    /// `brew tap` stops on each with "was moved" (`tap.rb:713`).
    public static func isMoved(_ name: String) -> Bool {
        let name = canonical(name)
        return name.hasPrefix("caskroom/") || name == "phinze/cask"
    }
}
