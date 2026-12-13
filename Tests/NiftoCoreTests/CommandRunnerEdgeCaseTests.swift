// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Synchronization
import Testing

@testable import NiftoCore

@Suite("CommandRunner edge cases", .timeLimit(.minutes(1)))
struct CommandRunnerEdgeCaseTests {

    @Test func throwsForAMissingExecutable() async {
        await #expect(throws: (any Error).self) {
            try await CommandRunner.run(executable: URL(fileURLWithPath: "/nonexistent/tool"), arguments: [])
        }
    }

    @Test func handlesOutputLargerThanThePipeBuffer() async throws {
        // 200 000 bytes: far more than a pipe holds (64 KB), must not deadlock.
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 200000 /dev/zero | tr '\\\\0' 'x'"]
        )
        #expect(result.standardOutput.count == 200_000)
    }

    @Test func cancellationStopsTheProcessAndThrows() async throws {
        let start = Date()
        let output = Mutex("")
        let collect: @Sendable (String) -> Void = { chunk in output.withLock { $0 += chunk } }
        let task = Task {
            try await CommandRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo ready; exec sleep 30"],
                onOutput: collect)
        }
        // Cancelled once the command runs, not before it starts: that case has its own path.
        try await waitForReady(output)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    /// brew runs children (curl, git, tar): stopping brew alone would leave them running.
    /// The command is interrupted as a whole, like Ctrl+C in Terminal.
    @Test func cancellationStopsTheChildrenToo() async throws {
        let pidFile = FileManager.default.temporaryDirectory.appending(path: "child-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        // The inner shell writes its pid, then becomes `sleep`: a foreground grandchild. The
        // `true` after it keeps the outer shell from replacing itself with the inner one.
        let script = #"sh -c 'echo $$ > "$0"; exec sleep 30' "$1"; true"#
        let task = Task {
            try await CommandRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script, "sh", pidFile.path])
        }
        func childPID() -> pid_t? {
            (try? String(contentsOf: pidFile, encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        _ = try await waitUntil { childPID() != nil }
        let child = try #require(childPID())
        // Never leave it behind, even if the test fails; only while it lives (its pid may be reused).
        defer { if kill(child, 0) == 0 { kill(child, SIGKILL) } }

        task.cancel()
        _ = try? await task.value

        // `kill(pid, 0)` checks that a process exists without sending it anything.
        #expect(try await waitUntil(attempts: 200) { kill(child, 0) != 0 })
    }

    /// Like Ctrl+C: brew catches the interrupt and stops cleanly (it removes a half-written
    /// download, for instance). A plain kill would not give it that chance.
    @Test func cancellationInterruptsRatherThanKills() async throws {
        let output = Mutex("")
        // A background job ignores the interrupt: the trap stops it itself.
        let script = "trap 'echo interrupted; kill $!; exit 130' INT; echo ready; sleep 30 & wait"
        let collect: @Sendable (String) -> Void = { chunk in output.withLock { $0 += chunk } }
        let task = Task {
            try await CommandRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], onOutput: collect)
        }
        try await waitForReady(output)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(output.withLock { $0.contains("interrupted") })
    }

    /// Waits until the script has printed "ready": its traps are set, so a cancel tests them.
    private func waitForReady(_ output: borrowing Mutex<String>) async throws {
        try #require(try await waitUntil { output.withLock { $0.contains("ready") } })
    }

    /// A command that ignores the interrupt is terminated after the grace period, so a stop
    /// always ends.
    @Test func aCommandIgnoringTheInterruptIsTerminatedLater() async throws {
        let output = Mutex("")
        let collect: @Sendable (String) -> Void = { chunk in output.withLock { $0 += chunk } }
        let task = Task {
            try await CommandRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "trap '' INT; echo ready; sleep 30"],
                interruptGracePeriod: .milliseconds(500), onOutput: collect)
        }
        try await waitForReady(output)
        let cancelled = Date()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // Not before the grace period: the interrupt came first, and was ignored.
        let elapsed = Date().timeIntervalSince(cancelled)
        #expect(elapsed >= 0.5)
        #expect(elapsed < 5)
    }

    @Test func doesNotWaitForeverOnAPipeHeldByAChild() async throws {
        // The shell exits at once but leaves a background child holding stdout. It prints
        // that child's pid, so the test can stop it: nothing is left running afterwards.
        let start = Date()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo done; sleep 30 & echo $!"]
        )
        let child = try #require(pid_t(result.standardOutput.split(separator: "\n").last ?? ""))
        defer { if kill(child, 0) == 0 { kill(child, SIGKILL) } }
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.hasPrefix("done"))
        #expect(Date().timeIntervalSince(start) < 10)
    }
}
