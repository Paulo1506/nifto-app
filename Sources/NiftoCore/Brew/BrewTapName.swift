// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Checks and normalizes source (tap) names and addresses before they reach brew as an argument.
///
/// Lines of brew's code cited here (under `Library/Homebrew`) are those of Homebrew 7.0.21.
public enum BrewTapName {

    /// ASCII only, as in `BrewValidation`.
    private static let allowedPartCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."
    )

    /// "user/repo": two parts of ASCII letters, digits, "_", "-", "."; neither starts with "-" or ".";
    /// no "..", each part 1...100 characters. Case is kept.
    ///
    /// The repo part is checked without the prefix brew drops: "x/homebrew-" would become "x/".
    public static func isValid(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && isValidPart(parts[0]) && isValidPart(withoutPrefix(parts[1]))
    }

    private static func isValidPart(_ part: Substring) -> Bool {
        guard (1...100).contains(part.count) else { return false }
        // A leading "-" would be read by brew as an option; `brew trust` reads a name starting with "." as a
        // local path (`trust.rb:330`, `tap.rb:145`), and brew refuses "." and ".." parts (`tap.rb:67-70`).
        guard !part.hasPrefix("-"), !part.hasPrefix("."), !part.contains("..") else { return false }
        return part.unicodeScalars.allSatisfy(allowedPartCharacters.contains)
    }

    /// The name as brew lists it: "user/homebrew-repo" → "user/repo", lowercased.
    ///
    /// brew drops one "homebrew-" or "linuxbrew-" from the start of the repo part only, matching case, then
    /// lowercases (`tap_constants.rb:44`, `tap.rb:74` and `tap.rb:309`).
    public static func canonical(_ name: String) -> String {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return name.lowercased() }
        return "\(parts[0])/\(withoutPrefix(parts[1]))".lowercased()
    }

    /// One prefix at most: brew's `sub` replaces the first match only (`tap.rb:74`).
    private static func withoutPrefix(_ repo: Substring) -> Substring {
        let prefix = ["homebrew-", "linuxbrew-"].first { repo.hasPrefix($0) }
        return repo.dropFirst(prefix?.count ?? 0)
    }

    /// "user/repo" for a valid 3-part name, nil for a 1-part name or an invalid one. Case is kept.
    public static func tap(ofPackage name: String) -> String? {
        guard BrewValidation.isValidPackageName(name) else { return nil }
        let parts = name.split(separator: "/")
        guard parts.count == 3 else { return nil }
        let tap = "\(parts[0])/\(parts[1])"
        return isValid(tap) ? tap : nil
    }

    // MARK: Addresses

    private static let remoteSchemes: Set<String> = ["https", "ssh", "file"]
    private static let maxRemoteLength = 2_000

    /// A source's own address: https:// or ssh:// with a host, file:// with a path, or git@host:path; at most
    /// 2 000 Unicode scalars. Schemes are lowercase: git 2.54 fails on "SSH://".
    ///
    /// The user and the host are ASCII. A path may hold other letters ("file:///Users/x/Développement"), but
    /// no space, no control or format character (Unicode Cc, Cf), and no accent without its letter.
    ///
    /// Neither the address nor its user, host or scp path starts with "-". brew would read the address as an
    /// option. git 2.54 blocks such a user, such an scp path and such a host with no user before it, but hands
    /// ssh a host written after "user@" as it is ("git@-oFoo=x:a").
    ///
    /// No credentials: https:// and file:// take no "user@" at all (a token is often written there), and
    /// an ssh user takes no ":password". brew hands the address to `git clone` and `git remote set-url`, which
    /// keep it in the source's git config (`tap.rb:790`, `tap.rb:910`), and prints it in `brew tap-info`
    /// (`tap.rb:1270`) and `brew bundle dump` (`bundle/tap.rb:91-99`).
    ///
    /// No "?" in https:// either (`hasQuery`).
    public static func isValidRemote(_ address: String) -> Bool {
        // Unicode scalars, not characters: an accent after "@" or "-" makes one `Character` with it, which
        // is no longer equal to "@" or "-".
        let scalars = address.unicodeScalars[...]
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
        // file:///path may have no host but needs a path; https and ssh need a host.
        return scheme == "file" ? path.count > 1 : hasHost(authority)
    }

    /// Whether the address holds a user name or a password that must not be there: any "user@" in https:// or
    /// file://, a ":password" after an ssh user. Only ssh names a user ("ssh://git@host/repo"); the key, not the
    /// address, proves who it is.
    ///
    /// "git:p@host:x" counts: git reads the path "p@host:x" on a host "git", but who types it means a password.
    public static func hasCredentials(_ address: String) -> Bool {
        // Unicode scalars, as in `isValidRemote`.
        let scalars = address.unicodeScalars[...]
        guard let separator = address.range(of: "://", options: .literal) else {
            // user@host:path: the first "@" ends the user, a later one is in the path.
            let start = scalars.prefix { $0 != "/" }
            guard let at = start.firstIndex(of: "@") else { return false }
            return start[..<at].contains(":")
        }
        let authority = scalars[separator.upperBound...].prefix { $0 != "/" }
        switch String(scalars[..<separator.lowerBound]) {
        case "https", "file": return authority.contains("@")
        case "ssh": return hasPassword(authority)
        default: return false
        }
    }

    /// Whether an https:// address has a "?". git adds its own path after it, so "https://host/r.git?token=abc"
    /// fails, and git's error shows the token (run with git 2.54). With ssh://, user@host:path and file://, "?" is a
    /// character of the path.
    public static func hasQuery(_ address: String) -> Bool {
        address.hasPrefix("https://") && address.unicodeScalars.contains("?")
    }

    /// No space, no control or format character, and no combining mark on its own: a mark follows a letter,
    /// a digit or another non-ASCII character, never "/", "@", "-"… nor the start.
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

    /// git@host:path, the scp-like form (`tap.rb:140-142`). The "user@" part is required here: brew's own
    /// test (`tap.rb:145`) would also take "javascript:x" for a host "javascript" and a path "x".
    private static func isValidScpAddress(_ address: Substring.UnicodeScalarView) -> Bool {
        guard let at = address.firstIndex(of: "@") else { return false }
        let user = address[..<at]
        let rest = address[address.index(after: at)...]
        guard let colon = rest.firstIndex(of: ":") else { return false }
        let host = rest[..<colon]
        let path = rest[rest.index(after: colon)...]
        guard user.allSatisfy(\.isASCII), host.allSatisfy(\.isASCII) else { return false }
        guard !user.isEmpty, !user.contains("/") else { return false }
        guard !host.isEmpty, !host.contains("/"), !host.contains("@"), host.first != "-" else { return false }
        return !path.isEmpty && path.first != "-"
    }

    /// "user:password@host": a ":" before the last "@" of the authority.
    private static func hasPassword(_ authority: Substring.UnicodeScalarView) -> Bool {
        guard let at = authority.lastIndex(of: "@") else { return false }
        return authority[..<at].contains(":")
    }

    private static func hasHost(_ authority: Substring.UnicodeScalarView) -> Bool {
        !hostAndPort(authority).prefix { $0 != ":" }.isEmpty
    }

    /// A user or host starting with "-" ("ssh://-oProxyCommand=x/a").
    private static func hasDashPart(_ authority: Substring.UnicodeScalarView) -> Bool {
        authority.first == "-" || hostAndPort(authority).first == "-"
    }

    private static func hostAndPort(_ authority: Substring.UnicodeScalarView) -> Substring.UnicodeScalarView {
        authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
    }

    /// The address without what may be secret in it, to show it: a source added in Terminal can hold a password or
    /// a token, which `isValidRemote` refuses.
    ///
    /// Everything before the last "@" of the host part goes: a token is often written alone there. With ssh://, only
    /// ":password" goes: the user is needed and is not a secret. The scheme is compared without case, since git takes
    /// "HTTPS://u:p@host". What follows a "?" goes too: it may be a token ("?token=…"). An address without "://" is
    /// returned as it is.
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

    /// homebrew/core and homebrew/cask, which `brew tap` refuses without `--force` unless
    /// HOMEBREW_NO_INSTALL_FROM_API is set (`tap.rb:768-772`).
    ///
    /// "homebrew" or "linuxbrew" with "core" or "homebrew" is the core source, only "homebrew/cask" the cask
    /// source (`tap.rb:76-77`). Compared lowercased, so a little wider than brew: "HOMEBREW/core" counts here
    /// and is an ordinary source for brew, which knows the user only as "homebrew" or "Homebrew" (`tap.rb:73`).
    public static func isCoreTap(_ name: String) -> Bool {
        let parts = canonical(name).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let (user, repo) = (parts[0], parts[1])
        if ["homebrew", "linuxbrew"].contains(user) && ["core", "homebrew"].contains(repo) { return true }
        return user == "homebrew" && repo == "cask"
    }

    /// Official sources brew no longer provides: `brew tap` stops on each with "was deprecated"
    /// (`tap.rb:711-712`). Compared lowercased, like `isCoreTap`.
    /// The 30 names of `DEPRECATED_OFFICIAL_TAPS` (`official_taps.rb:4-35`), each as "homebrew/<name>".
    public static let retiredOfficial: Set<String> = Set(
        [
            "aliases", "apache", "binary", "bundle", "cask-drivers", "cask-eid", "cask-fonts", "cask-versions",
            "command-not-found", "completions", "devel-only", "dupes", "emacs", "formula-analytics", "fuse", "games",
            "gui", "head-only", "linux-fonts", "livecheck", "nginx", "php", "portable-ruby", "python", "science",
            "services", "test-bot", "tex", "versions", "x11",
        ].map { "homebrew/\($0)" })
}
