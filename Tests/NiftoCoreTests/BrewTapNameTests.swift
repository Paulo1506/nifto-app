// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

/// Lines of brew's code cited here (under `Library/Homebrew`) are those of Homebrew 7.0.21.
@Suite("BrewTapName")
struct BrewTapNameTests {

    @Test(arguments: ["user/repo", "User/homebrew-Repo", "a.b/c-d_e"])
    func checksSourceNames(_ name: String) {
        #expect(BrewTapName.isValid(name))
    }

    // One input per guard.
    @Test(arguments: [
        "x",  // one part
        "x/y/z",  // three parts
        "x//y",  // three parts, one empty
        "-x/y",  // user starts with "-"
        "x/-y",  // repo starts with "-"
        ".x/y",  // user starts with "."
        "x/y..z",  // ".."
        "x/ü",  // not ASCII
        "x/",  // empty repo
        "x/" + String(repeating: "a", count: 101),  // part too long
        "x/homebrew-",  // nothing after the prefix brew drops
        "x/homebrew--y",  // "-" after the prefix
        "x/linuxbrew-.y",  // "." after the prefix
    ])
    func refusesSourceNames(_ name: String) {
        #expect(!BrewTapName.isValid(name))
    }

    @Test func acceptsAPartOfAHundredCharacters() {
        #expect(BrewTapName.isValid("x/" + String(repeating: "a", count: 100)))
    }

    @Test func canonicalDropsThePrefix() {
        #expect(BrewTapName.canonical("User/homebrew-Repo") == "user/repo")
        #expect(BrewTapName.canonical("x/linuxbrew-y") == "x/y")
        // brew's `sub` drops one prefix only (`tap.rb:74`).
        #expect(BrewTapName.canonical("x/homebrew-linuxbrew-y") == "x/linuxbrew-y")
        // brew drops the prefix on the repo part only (`tap.rb:74`).
        #expect(BrewTapName.canonical("homebrew-x/y") == "homebrew-x/y")
        // brew's prefix match is case-sensitive and runs before it lowercases (`tap.rb:74`, `tap.rb:309`).
        #expect(BrewTapName.canonical("x/Homebrew-y") == "x/homebrew-y")
        // Not "user/repo": only lowercased.
        #expect(BrewTapName.canonical("A/homebrew-B/C") == "a/homebrew-b/c")
        #expect(BrewTapName.canonical("x//homebrew-y") == "x//homebrew-y")
    }

    @Test func findsTheSourceOfAPackage() {
        #expect(BrewTapName.tap(ofPackage: "getsentry/tools/sentry-cli") == "getsentry/tools")
        #expect(BrewTapName.tap(ofPackage: "wget") == nil)
        #expect(BrewTapName.tap(ofPackage: "x/y") == nil)
        #expect(BrewTapName.tap(ofPackage: "x/y/é") == nil)  // refused by the package name check
        #expect(BrewTapName.tap(ofPackage: "x/-y/z") == nil)  // refused by the source name check
    }

    @Test(arguments: [
        "https://gitlab.com/a/b.git", "git@gitlab.com:a/b.git", "ssh://git@host/a", "ssh://git@host:22/a",
        "file:///Users/x/tap", "file://host/x",
        "file:///Users/x/D\u{E9}veloppement/tap",  // "é" as one scalar
        "file:///Users/x/De\u{301}veloppement/tap",  // "é" as a letter and its accent
        "file:///x/1\u{301}/tap",  // an accent on a digit
        "file:///x/\u{2764}\u{FE0F}/tap",  // an emoji and its variation selector, a mark too
        "https://host/\u{E9}", "git@host:\u{E9}/a",  // only the user and the host are ASCII
    ])
    func checksRemotes(_ address: String) {
        #expect(BrewTapName.isValidRemote(address))
    }

    // One input per guard: each is refused by its own guard only.
    @Test(arguments: [
        "-x@host:a",  // leading "-"
        "https://a/b c",  // space
        "https://a/\u{7}b",  // control character
        "javascript:x",  // neither a listed scheme nor user@host:path
        "http://host/x",  // scheme not listed
        "SSH://git@host/a",  // scheme not in lowercase
        "https://a/\u{A0}b",  // no-break space
        "https://a/\u{200B}b",  // format character (Unicode Cf)
        "file:///\u{301}a",  // accent without its letter
        "https://h\u{F4}te/a",  // host not ASCII
        "ssh://us\u{E9}r@host/a",  // URL user not ASCII
        "git@h\u{F4}te:a",  // scp host not ASCII
        "us\u{E9}r@host:a",  // scp user not ASCII
        "https://token@github.com/a/b",  // https with a user (where a token goes)
        "file://u@host/x",  // file with a user
        "ssh://u:p@host/x",  // password for the ssh user
        "ssh://a@b:c@host/x",  // password after a first "@"
        "git:p@host:x",  // password in user@host:path
        "ssh://-oProxyCommand=x@host/a",  // URL user starts with "-"
        "ssh://-oProxyCommand=x/a",  // URL host starts with "-"
        "ssh://a@b@-host/x",  // host after the last "@" starts with "-"
        "git@-oProxyCommand=x:a",  // scp host starts with "-"
        "git@host:--upload-pack=x",  // scp path starts with "-"
        "https:///x",  // no host
        "https://:443/x",  // a port, no host
        "ssh://git@/x",  // a user, no host
        "file://x",  // file:// without a path
        "file:///",  // file:// with an empty path
        "git@host:",  // no path
        "git@host",  // no ":"
        "@host:x",  // scp, no user
        "a/b@host:x",  // "/" in the scp user
        "git@:x",  // scp, no host
        "git@ho/st:x",  // "/" in the scp host
        "git@a@b:x",  // "@" in the scp host
        "https://host/" + String(repeating: "a", count: 1_988),  // 2 001 characters
    ])
    func refusesRemotes(_ address: String) {
        #expect(!BrewTapName.isValidRemote(address))
    }

    @Test func refusesAnEmptyRemote() {
        #expect(!BrewTapName.isValidRemote(""))
    }

    @Test func theLengthOfARemoteCountsEveryScalar() {
        let address = "https://host/a" + String(repeating: "\u{301}", count: 1_987)
        #expect(address.count == 14)
        #expect(!BrewTapName.isValidRemote(address))
    }

    @Test func acceptsARemoteOfTwoThousandCharacters() {
        let address = "https://host/" + String(repeating: "a", count: 1_987)
        #expect(address.count == 2_000)
        #expect(BrewTapName.isValidRemote(address))
    }

    // One input per guard.
    @Test(arguments: [
        ("https://token@github.com/a/b", true),
        ("https://u:p@host/x", true),
        ("file://u@host/x", true),
        ("ssh://u:p@host/a", true),
        ("git:p@host:x", true),
        ("git@host:a", false),
        ("ssh://git@host/a", false),  // ssh needs its user
        ("https://host/a", false),
        ("git@host:a@b", false),  // the first "@" ends the user
        ("https://host/@a/b", false),  // "@" in the path
        ("a/b:c@host:x", false),  // nothing is read past the first "/"
    ])
    func findsCredentialsInAnAddress(_ address: String, _ expected: Bool) {
        #expect(BrewTapName.hasCredentials(address) == expected)
    }

    @Test(arguments: ["git@host:a@b", "https://host/@a/b"])
    func acceptsAnAtSignInThePath(_ address: String) {
        #expect(BrewTapName.isValidRemote(address))
    }

    @Test(arguments: [
        ("https://host/r.git?token=abc", true),
        ("https://host/r?", true),
        ("https://host/r", false),
        ("ssh://git@host/r?x", false),
        ("git@host:r?x", false),
        ("file:///r?x", false),
    ])
    func findsAQueryInAnAddress(_ address: String, _ expected: Bool) {
        #expect(BrewTapName.hasQuery(address) == expected)
        #expect(BrewTapName.isValidRemote(address) == !expected)
    }

    // One input per guard.
    @Test(arguments: [
        ("https://u:p@h/r", "https://h/r"),
        ("https://token@h/r", "https://h/r"),
        ("http://u@h/r", "http://h/r"),
        ("file://u@h/r", "file://h/r"),
        ("https://a@b@h/r", "https://h/r"),  // the last "@"
        ("HTTPS://u:p@h/r", "HTTPS://h/r"),
        ("ftp://u:p@h/r", "ftp://h/r"),
        ("SSH://u:p@h/r", "SSH://u@h/r"),
        ("ssh://u:p@h/r", "ssh://u@h/r"),  // ssh needs its user
        ("ssh://git@h/r", "ssh://git@h/r"),
        ("git@h:r", "git@h:r"),
        ("https://h/a@b", "https://h/a@b"),  // "@" in the path
        ("https://h/r", "https://h/r"),
        ("ssh://:p@h/r", "ssh://h/r"),  // no user left
        ("https://u:p@\u{301}h/r", "https://\u{301}h/r"),  // the accent makes one `Character` with "@"
        ("https://h/r?token=abc", "https://h/r"),
        ("https://u:p?w@h/r", "https://h/r"),  // "?" in the password
        ("ssh://git@h/r?token=abc", "ssh://git@h/r"),
    ])
    func removesCredentialsFromAnAddress(_ address: String, _ expected: String) {
        #expect(BrewTapName.withoutCredentials(address) == expected)
    }

    @Test func knowsOfficialNames() {
        #expect(BrewTapName.isCoreTap("homebrew/core"))
        #expect(BrewTapName.isCoreTap("Homebrew/homebrew-cask"))
        // brew reads these as homebrew/core too (`tap.rb:76`).
        #expect(BrewTapName.isCoreTap("homebrew/homebrew"))
        #expect(BrewTapName.isCoreTap("linuxbrew/core"))
        #expect(BrewTapName.isCoreTap("Linuxbrew/homebrew"))
        // Only Homebrew's user has the cask source (`tap.rb:77`).
        #expect(!BrewTapName.isCoreTap("linuxbrew/cask"))
        #expect(!BrewTapName.isCoreTap("homebrew/services"))
        #expect(!BrewTapName.isCoreTap("homebrew/core/wget"))

        #expect(BrewTapName.retiredOfficial.contains(BrewTapName.canonical("homebrew/homebrew-services")))
        #expect(BrewTapName.retiredOfficial.contains("homebrew/aliases"))
        #expect(BrewTapName.retiredOfficial.contains("homebrew/php"))
        #expect(BrewTapName.retiredOfficial.contains("homebrew/x11"))
        // DEPRECATED_OFFICIAL_TAPS of Homebrew 7.0.21 has 30 names.
        #expect(BrewTapName.retiredOfficial.count == 30)
        #expect(!BrewTapName.retiredOfficial.contains("homebrew/core"))
    }

    @Test func knowsMovedSources() {
        #expect(BrewTapName.isMoved("caskroom/versions"))
        #expect(BrewTapName.isMoved("Caskroom/homebrew-cask"))
        #expect(BrewTapName.isMoved("phinze/cask"))
        #expect(!BrewTapName.isMoved("phinze/tap"))
        #expect(!BrewTapName.isMoved("acme/caskroom"))
    }
}
