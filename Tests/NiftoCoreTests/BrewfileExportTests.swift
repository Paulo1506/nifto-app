// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("BrewfileExport", .timeLimit(.minutes(1)))
struct BrewfileExportTests {

    // MARK: Credentials

    @Test func credentialsAreRemovedFromAddresses() {
        let result = BrewfileExport.withoutCredentials(#"tap "u/r", "https://ann:s3cret@git.example.com/r.git""#)
        #expect(result.text == #"tap "u/r", "https://git.example.com/r.git""#)
        #expect(result.sources == ["u/r"])
    }

    @Test(arguments: [
        #"tap "u/r", "git@host:r.git""#,
        #"tap "u/s", "ssh://git@host/s.git""#,
        #"tap "u/t", "https://host/a@b.git""#,
        #"tap "u/v", "https://host/v.git""#,
        "\n",  // nothing installed
        "",
    ])
    func addressesWithoutCredentialsStay(_ line: String) {
        let result = BrewfileExport.withoutCredentials(line)
        #expect(result.text == line)
        #expect(result.sources.isEmpty)
    }

    @Test func everyCredentialGoes() {
        let result = BrewfileExport.withoutCredentials(
            """
            tap "z/z", "https://ann:s3cret@host/z.git"
            tap "a/a", "https://ann:p%40ss@host/a.git", trusted: true
            tap "z/z", "https://bob:other@host/z.git"
            """)
        #expect(
            result.text == """
                tap "z/z", "https://host/z.git"
                tap "a/a", "https://host/a.git", trusted: true
                tap "z/z", "https://host/z.git"
                """)
        #expect(result.sources == ["z/z", "a/a"])
    }

    @Test(arguments: [
        """
        tap "getsentry/tools", trusted: { formulae: ["sentry-cli"] }

        # Reads https://ann:s3cret@host/r.git
        brew "jq", args: ["HEAD"], link: false
        # Cafe\u{301} editor
        cask "zed", args: { appdir: "~/Applications" }

        """,
        "\n",
        "",
    ])
    func theRestIsUntouched(_ rest: String) {
        let source = #"tap "u/r", "https://ann@host/r.git""# + "\n"
        let result = BrewfileExport.withoutCredentials(source + rest)
        #expect(Array(result.text.utf8) == Array((#"tap "u/r", "https://host/r.git""# + "\n" + rest).utf8))
        #expect(result.sources == ["u/r"])
    }

    @Test func aTokenAloneIsRemoved() {
        let result = BrewfileExport.withoutCredentials(#"tap "x/y", "https://token@github.com/x/homebrew-y.git""#)
        #expect(result.text == #"tap "x/y", "https://github.com/x/homebrew-y.git""#)
        #expect(result.sources == ["x/y"])
    }

    @Test(arguments: [
        ("http://ann@host/s.git", "http://host/s.git"),
        ("file://ann@host/s.git", "file://host/s.git"),
        ("HTTPS://ann:s3cret@host/s.git", "HTTPS://host/s.git"),
    ])
    func everySchemeWithCredentialsIsCleaned(_ address: String, _ expected: String) {
        let result = BrewfileExport.withoutCredentials("tap \"u/s\", \"\(address)\"")
        #expect(result.text == "tap \"u/s\", \"\(expected)\"")
        #expect(result.sources == ["u/s"])
    }

    @Test func anSSHAddressLosesOnlyItsPassword() {
        let result = BrewfileExport.withoutCredentials(#"tap "u/r", "ssh://ann:s3cret@host/r.git""#)
        #expect(result.text == #"tap "u/r", "ssh://ann@host/r.git""#)
        #expect(result.sources == ["u/r"])
    }

    @Test func whatFollowsAQuestionMarkGoes() {
        let result = BrewfileExport.withoutCredentials(#"tap "u/r", "https://host/r.git?token=abc""#)
        #expect(result.text == #"tap "u/r", "https://host/r.git""#)
        #expect(result.sources == ["u/r"])
    }

    /// Swift reads "\r\n" as one `Character`, which is not "\n".
    @Test func windowsLineEndingsHideNothing() {
        let result = BrewfileExport.withoutCredentials(
            "brew \"a\"\r\ntap \"u/r\", \"https://token@host/r.git\"\r\nbrew \"b\"\r\n")
        #expect(result.text == "brew \"a\"\r\ntap \"u/r\", \"https://host/r.git\"\r\nbrew \"b\"\r\n")
        #expect(result.sources == ["u/r"])
    }

    /// With `HOMEBREW_GITHUB_API_TOKEN` set, brew writes Ruby code, quotes included, in place of the token.
    @Test(arguments: ["", ", trusted: true", #", trusted: { formulae: ["a"] }"#])
    func aTokenWrittenAsRubyIsRemoved(_ options: String) {
        let token = ##"#{ENV.fetch("HOMEBREW_GITHUB_API_TOKEN")}"##
        let result = BrewfileExport.withoutCredentials(
            "tap \"a/b\"\ntap \"x/y\", \"https://\(token)@github.com/x/y.git\"\(options)\nbrew \"b\"\n")
        #expect(result.text == "tap \"a/b\"\ntap \"x/y\", \"https://github.com/x/y.git\"\(options)\nbrew \"b\"\n")
        #expect(result.sources == ["x/y"])
    }

    // MARK: Asking brew

    @Test func dumpAsksForTheThreeTypes() async throws {
        let brew = try FakeBrew(#"echo "auto=$HOMEBREW_NO_AUTO_UPDATE"; echo 'brew "jq"'"#)
        let text = try await BrewClient(executable: brew.url).dumpBrewfile()
        #expect(text == "auto=1\nbrew \"jq\"\n")
        #expect(brew.calls == ["bundle dump --file=- --formula --cask --tap"])
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedDumpThrowsBrewsLine() async throws {
        let brew = try FakeBrew("echo 'Error: boom' >&2; exit 1")
        let error = await #expect(throws: BrewError.self) {
            try await BrewClient(executable: brew.url).dumpBrewfile()
        }
        guard case .commandFailed(let exitCode, let errorOutput, _) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        #expect(exitCode == 1)
        #expect(errorOutput.contains("Error: boom"))
        withExtendedLifetime(brew) {}
    }
}
