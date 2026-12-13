// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization
import Testing

@testable import NiftoCore

@Suite("CommandRunner", .timeLimit(.minutes(1)))
struct CommandRunnerTests {

    @Test func collectsOutputAndExitCode() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo out; echo err >&2; exit 3"]
        )
        #expect(result.exitCode == 3)
        #expect(result.standardOutput == "out\n")
        #expect(result.standardError == "err\n")
    }

    @Test func streamsOutput() async throws {
        let chunks = Chunks()
        _ = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/echo"),
            arguments: ["hello"],
            onOutput: { chunks.add($0) }
        )
        #expect(chunks.joined == "hello\n")
    }

    /// brew writes its errors and many progress lines to stderr: they must reach the
    /// output panel too, not only the final result.
    @Test func streamsStandardErrorToo() async throws {
        let chunks = Chunks()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo problem >&2"],
            onOutput: { chunks.add($0) }
        )
        #expect(result.standardError == "problem\n")
        #expect(chunks.joined == "problem\n")
    }

    /// brew gets its own environment (PATH, no auto-update, no colors…): it must reach the process.
    @Test func appliesTheGivenEnvironment() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"printf '%s' "$NIFTO_TEST_VALUE""#],
            environment: ["NIFTO_TEST_VALUE": "from-the-caller"]
        )
        #expect(result.standardOutput == "from-the-caller")
    }

    /// A command that asks a question must get end-of-file at once, not wait forever for
    /// keyboard input that a menu bar app can never give.
    @Test func standardInputIsTheNullDevice() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "test /dev/stdin -ef /dev/null"]
        )
        #expect(result.exitCode == 0)
    }

    /// A character cut off by the end of the stream is still shown (as "\u{FFFD}"), so the
    /// streamed text matches the collected one.
    @Test func streamsAnUnfinishedCharacterAtTheEnd() async throws {
        let chunks = Chunks()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: [#"ok\360\237"#],  // the first 2 of the 4 bytes of 🍺
            onOutput: { chunks.add($0) }
        )
        #expect(result.standardOutput == "ok\u{FFFD}")
        #expect(chunks.joined == result.standardOutput)
    }
}

/// Thread-safe: `values` lives in a `Mutex`.
private final class Chunks: Sendable {
    private let values = Mutex<[String]>([])
    func add(_ value: String) { values.withLock { $0.append(value) } }
    var joined: String { values.withLock { $0.joined() } }
}
