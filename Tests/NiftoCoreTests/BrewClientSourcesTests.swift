// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("BrewClient, sources", .timeLimit(.minutes(1)))
struct BrewClientSourcesTests {

    /// Without the variable, brew asks the GitHub API about each third-party source on its default address.
    /// It comes on top of the usual variables.
    @Test func tapsReadWithoutTheGitHubAPI() async throws {
        let seen = FileManager.default.temporaryDirectory.appending(path: "fake-brew-env-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: seen) }
        let brew = try FakeBrew("echo \"$HOMEBREW_NO_GITHUB_API $HOMEBREW_NO_AUTO_UPDATE\" > '\(seen.path)'; echo '[]'")
        let client = BrewClient(executable: brew.url)

        let taps = try await client.taps()

        #expect(taps.isEmpty)
        #expect(brew.calls == ["tap-info --json --installed"])
        #expect(try String(contentsOf: seen, encoding: .utf8) == "1 1\n")
        withExtendedLifetime(brew) {}
    }

    @Test func readsTheTrustListFromBrew() async throws {
        let brew = try FakeBrew(#"echo '{"taps":["a/b"],"formulae":["a/b/c"],"casks":[],"commands":[]}'"#)
        let list = try await BrewClient(executable: brew.url).trustList()
        #expect(list == BrewTrustList(formulae: ["a/b/c"], casks: []))
        #expect(brew.calls == ["trust --json=v1"])
        withExtendedLifetime(brew) {}
    }

    /// brew's answer to a command it does not know: its general help, the error, sometimes a suggestion.
    @Test func trustListIsNilWithoutTheCommand() async throws {
        let old = try FakeBrew(
            #"""
            printf 'Example usage:\n\nError: Invalid usage: Unknown command: brew trust\nDid you mean untap?\n' >&2
            exit 1
            """#)
        #expect(try await BrewClient(executable: old.url).trustList() == nil)
        withExtendedLifetime(old) {}

        let failing = try FakeBrew("echo 'Error: Permission denied' >&2; exit 1")
        await #expect(throws: BrewError.self) { try await BrewClient(executable: failing.url).trustList() }
        withExtendedLifetime(failing) {}
    }

    @Test func seesTwoTrustLists() {
        let old = "/Users/x/.homebrew/trust.json"
        let new = "/Users/x/.config/homebrew/trust.json"
        func hasTwo(_ files: Set<String>, _ environment: [String: String] = [:]) -> Bool {
            BrewClient.hasTwoTrustLists(
                home: URL(filePath: "/Users/x"), environment: environment, fileExists: files.contains)
        }
        #expect(hasTwo([old, new]))
        #expect(hasTwo([old, new], ["XDG_CONFIG_HOME": ""]))
        #expect(!hasTwo([old, new], ["XDG_CONFIG_HOME": "/Users/x/.config"]))
        #expect(!hasTwo([old, new], ["HOMEBREW_XDG_CONFIG_HOME": "/Users/x/.config"]))
        #expect(!hasTwo([old]))
        #expect(!hasTwo([new]))
    }
}
