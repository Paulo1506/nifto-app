// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import Nifto

/// What the user types to add a source, without a view.
@Suite("Homebrew add source check")
struct AddSourceCheckTests {

    private static func problem(_ name: String, address: String = "", isAdded: Bool = false) -> AddSourceCheck.Problem?
    {
        switch AddSourceCheck.check(name: name, address: address, isAdded: { _ in isAdded }) {
        case .success: nil
        case .failure(let problem): problem
        }
    }

    @Test func aTypedNameIsCleanedUp() throws {
        let sentry = try AddSourceCheck.check(name: " Getsentry/homebrew-tools ", address: "", isAdded: { _ in false })
            .get()
        #expect(sentry.name == "getsentry/tools")
        #expect(sentry.remote == nil)

        let linux = try AddSourceCheck.check(name: "x/linuxbrew-y", address: "", isAdded: { _ in false }).get()
        #expect(linux.name == "x/y")

        let spaces = try AddSourceCheck.check(name: "acme/tap", address: "   ", isAdded: { _ in false }).get()
        #expect(spaces.remote == nil)
    }

    @Test(arguments: ["x", "x/y/z", "-x/y", "x/ü"])
    func badNamesAreRefused(_ name: String) {
        #expect(Self.problem(name) == .invalidName)
    }

    @Test(arguments: [
        ("homebrew/core", AddSourceCheck.Problem.coreSource),
        ("Homebrew/homebrew-cask", .coreSource),
        ("linuxbrew/core", .coreSource),
        ("homebrew/services", .retired),
        ("homebrew/php", .retired),
    ])
    func homebrewsOwnSourcesAreRefused(_ name: String, _ expected: AddSourceCheck.Problem) {
        #expect(Self.problem(name) == expected)
    }

    @Test func aSourceAlreadyThereIsRefused() {
        var asked: [String] = []
        let result = AddSourceCheck.check(name: "Acme/homebrew-Tap", address: "") { name in
            asked.append(name)
            return true
        }

        #expect(asked == ["acme/tap"])
        #expect(throws: AddSourceCheck.Problem.alreadyAdded) { try result.get() }
        #expect(Self.problem("acme/tap", isAdded: false) == nil)
    }

    @Test(arguments: [
        ("https://u:p@h/r", AddSourceCheck.Problem.credentialsInAddress),
        ("https://token@github.com/a/b", .credentialsInAddress),
        ("https://token@h/r?a=b", .credentialsInAddress),  // a user and a "?": the user first
        ("https://github.com/a/b?tab=readme", .queryInAddress),
        ("-oProxy=x", .invalidAddress),
    ])
    func anAddressIsCheckedToo(_ address: String, _ expected: AddSourceCheck.Problem) throws {
        #expect(Self.problem("acme/tap", address: address) == expected)

        let gitLab = "https://gitlab.com/a/b.git"
        #expect(
            try AddSourceCheck.check(name: "acme/tap", address: gitLab, isAdded: { _ in false }).get().remote == gitLab)
    }
}
