// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

/// Why `brew update` failed, read from what brew and git print.
@Suite("BrewCheckFailure")
struct BrewCheckFailureTests {

    /// Homebrew 7.0.22's words, and the ones that replace them in the next version.
    @Test(arguments: [
        (
            "fatal: unable to access 'https://github.com/Homebrew/brew/': Could not resolve host: github.com",
            BrewCheckFailure.Reason.offline
        ),
        (
            "fatal: unable to access 'https://192.0.2.1/x.git/': Failed to connect to 192.0.2.1 port 443 after 75001 ms: "
                + "Couldn't connect to server", .offline
        ),
        ("Error: Another `brew update` process is already running.", .busyElsewhere),
        ("Error: Cannot lock internal/packages.arm64_golden_gate.jws.json for download!", .busyElsewhere),
        ("Error: /opt/homebrew is not writable. You should change the", .notWritable),
        ("Error: Homebrew cannot write to /opt/homebrew.", .notWritable),
        ("Error: Can't create `brew update` lock in /opt/homebrew/var/homebrew/locks!", .notWritable),
        ("Error: Homebrew cannot create a lock for `brew update` in /opt/homebrew/var/homebrew/locks.", .notWritable),
        ("error: cannot open '.git/FETCH_HEAD': Permission denied", .notWritable),
        // brew says it cannot lock the file when it may not open it.
        (
            "update.sh: line 9: x.download.lock: Permission denied\nCannot lock x for download.", .notWritable
        ),
        ("  homebrew-core is a shallow clone.", .shallowClone),
    ])
    func brewsWordsGiveTheReason(line: String, reason: BrewCheckFailure.Reason) {
        #expect(BrewCheckFailure.reason(in: "==> Updating Homebrew...\n\(line)\nmore") == reason)
    }

    /// An SSH key refused is about a private source, not about Homebrew's folder. The last one is what brew printed for a
    /// catalogue replaced by a web page.
    @Test(arguments: [
        "", "Error: something else",
        "git@github.com: Permission denied (publickey).\nError: Fetching /opt/homebrew/Library/Taps/me/x failed!",
        """
        Updated internal/packages.arm64_golden_gate.jws.json.
        Error: Cannot download non-corrupt http://127.0.0.1:8765/internal/packages.arm64_golden_gate.jws.json!
        """,
    ])
    func anythingElseIsOther(output: String) {
        #expect(BrewCheckFailure.reason(in: output) == .other)
    }

    @Test func onlyTheLastTwentyLinesAreKept() {
        let output = (1...30).map { "line \($0)\n\n" }.joined()

        #expect(BrewCheckFailure.lastLines(of: output) == (11...30).map { "line \($0)" })
    }

    @Test func aFailureIsStoredAsJson() throws {
        let failure = BrewCheckFailure(
            reason: .offline, date: Date(timeIntervalSince1970: 1_800_000_000), lastLines: ["Error: x"])
        let data = try JSONEncoder().encode(failure)

        #expect(try JSONDecoder().decode(BrewCheckFailure.self, from: data) == failure)
    }
}
