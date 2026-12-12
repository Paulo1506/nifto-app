// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The gate every followed brew command goes through, driven by a fake brew script.
@MainActor
@Suite("BrewSession", .serialized, .timeLimit(.minutes(1)))
struct BrewSessionTests {

    private func makeSession(_ brew: FakeBrew) -> BrewSession {
        BrewSession(client: BrewClient(executable: brew.url))
    }

    /// Starts `write` in its own task and returns once the brew process itself runs (it logs
    /// its call first): `isRunning` alone turns true before the process is launched, and a
    /// cancel at that point would never reach a live process.
    private func start(
        _ write: BrewWrite, on session: BrewSession, brew: FakeBrew
    ) async throws -> Task<BrewSession.Outcome, Never> {
        let task = Task { await session.run(write) }
        try await waitUntilBrewRuns(brew)
        return task
    }

    private func waitUntilBrewRuns(_ brew: FakeBrew) async throws {
        try #require(try await waitUntil { !brew.calls.isEmpty })
    }

    @Test func aCommandStreamsItsOutputUnderItsCommandLine() async throws {
        let brew = try FakeBrew("echo 'Upgrading wget'")
        let session = makeSession(brew)

        let outcome = await session.run(try .upgrade(["wget"], kind: .formula))

        #expect(outcome.succeeded)
        #expect(session.output.text.contains("$ brew upgrade --formula wget\nUpgrading wget"))
        #expect(!session.isRunning)
        #expect(session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aFailureIsExplainedInTheBanner() async throws {
        let brew = try FakeBrew("echo 'Error: Refusing to uninstall because it is required by curl' >&2; exit 1")
        let session = makeSession(brew)

        let outcome = await session.run(try .uninstall(["wget"], kind: .formula))

        #expect(outcome.failed)
        #expect(outcome.didRun)
        #expect(session.errorMessage?.contains("depend on were not removed") == true)
        #expect(!session.isRunning)
        withExtendedLifetime(brew) {}
    }

    /// Each known failure gets its own explanation; an unknown one gets the generic message
    /// with its exit code.
    @Test(arguments: [
        ("Error: sudo: a terminal is required to read the password", "administrator password"),
        ("Error: No available formula with the name \"wgett\".", "No package with this name"),
        ("Error: something else went wrong", "code 1"),
    ])
    func eachKnownFailureHasItsExplanation(errorOutput: String, explanation: String) async throws {
        let brew = try FakeBrew("echo '\(errorOutput)' >&2; exit 1")
        let session = makeSession(brew)

        _ = await session.run(try .install("wget", kind: .formula))

        #expect(session.errorMessage?.contains(explanation) == true)
        withExtendedLifetime(brew) {}
    }

    /// An answer brew should not give is not shown raw: the banner says what to do.
    @Test func anUnexpectedAnswerIsExplained() {
        // Never runs: the error is reported directly, as the module does for its reads.
        let session = BrewSession(client: BrewClient(executable: URL(filePath: "/nonexistent")))
        session.report(BrewParser.ParseError.invalidJSON(details: "formulae"))

        #expect(session.errorMessage?.contains("unexpected answer") == true)
    }

    /// `brew doctor` with warnings exits with 1: a result, not an error.
    @Test func anAcceptedExitCodeIsASuccess() async throws {
        let brew = try FakeBrew("echo 'Warning: deprecated formulae'; exit 1")
        let session = makeSession(brew)

        let outcome = await session.run(.doctor)

        #expect(outcome.succeeded)
        #expect(session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// One command at a time, and a second one is refused, not queued: a destructive action
    /// firing minutes later would be a trap.
    @Test func aSecondCommandIsRefusedWhileOneRuns() async throws {
        let brew = try FakeBrew("sleep 1")
        let session = makeSession(brew)

        let first = try await start(.update, on: session, brew: brew)
        let second = await session.run(.doctor)

        #expect(!second.didRun)
        #expect(session.errorMessage?.contains("Another Homebrew command") == true)
        #expect(await first.value.succeeded)
        #expect(brew.calls == ["update"])
        withExtendedLifetime(brew) {}
    }

    /// The user stops the command: brew ends quickly, without an error, and the caller goes on
    /// (it still has to reload what the command may have changed).
    @Test func cancelStopsBrewWithoutStoppingTheCaller() async throws {
        let brew = try FakeBrew("sleep 30")
        let session = makeSession(brew)
        let clock = ContinuousClock.now

        let caller = Task {
            let outcome = await session.run(.update)
            return (outcome, Task.isCancelled)
        }
        try await waitUntilBrewRuns(brew)
        session.cancel()
        let (outcome, callerCancelled) = await caller.value

        #expect(outcome.cancelled)
        #expect(outcome.didRun)
        #expect(!callerCancelled)
        #expect(session.errorMessage == nil)
        #expect(!session.isRunning)
        #expect(ContinuousClock.now - clock < .seconds(5))
        withExtendedLifetime(brew) {}
    }

    /// brew takes a moment to clean up after the interrupt: the screen shows it is stopping
    /// for that whole time, then nothing runs.
    @Test func showsItIsStoppingUntilBrewHasStopped() async throws {
        let brew = try FakeBrew("trap 'echo cleaning; sleep 0.5; exit 130' INT; echo ready; sleep 30")
        let session = makeSession(brew)

        let caller = Task { await session.run(.update) }
        try #require(try await waitUntil { session.output.text.contains("ready") })
        #expect(session.runningWrite == .update)
        #expect(!session.isStopping)
        session.cancel()
        // brew is cleaning up: it has caught the interrupt and not exited yet.
        try #require(try await waitUntil { session.output.text.contains("cleaning") })
        #expect(session.isStopping)
        #expect(session.isRunning)

        #expect(await caller.value.cancelled)
        #expect(!session.isStopping)
        #expect(session.runningWrite == nil)
        withExtendedLifetime(brew) {}
    }

    /// The module turned off cancels its tasks: brew must stop with them.
    @Test func cancellingTheCallerStopsBrew() async throws {
        let brew = try FakeBrew("sleep 30")
        let session = makeSession(brew)
        let clock = ContinuousClock.now

        let caller = try await start(.update, on: session, brew: brew)
        caller.cancel()

        #expect(await caller.value.cancelled)
        #expect(session.errorMessage == nil)
        #expect(!session.isRunning)
        #expect(ContinuousClock.now - clock < .seconds(5))
        withExtendedLifetime(brew) {}
    }

    /// After a stop, the next command runs normally.
    @Test func theSessionIsFreeAgainAfterACancel() async throws {
        let brew = try FakeBrew(#"if [ "$1" = update ]; then sleep 30; fi"#)
        let session = makeSession(brew)

        let first = try await start(.update, on: session, brew: brew)
        session.cancel()
        _ = await first.value
        let next = await session.run(.doctor)

        #expect(next.succeeded)
        withExtendedLifetime(brew) {}
    }

    /// The module turned off then on again gets a new session while the old brew may still be
    /// cleaning up after the interrupt: the new session refuses a command until that brew ends.
    @Test func aNewSessionWaitsForTheBrewAnOldOneIsStopping() async throws {
        let brew = try FakeBrew(
            #"if [ "$1" = update ]; then trap 'echo cleaning; sleep 1; exit 130' INT; echo ready; sleep 30; fi"#)
        let old = makeSession(brew)
        let caller = Task { await old.run(.update) }
        try #require(try await waitUntil { old.output.text.contains("ready") })
        caller.cancel()
        try #require(try await waitUntil { old.output.text.contains("cleaning") })

        let new = makeSession(brew)
        let whileStopping = await new.run(.doctor)

        #expect(!whileStopping.didRun)
        #expect(new.errorMessage?.contains("Another Homebrew command") == true)
        #expect(await caller.value.cancelled)
        #expect(await new.run(.doctor).succeeded)
        #expect(brew.calls == ["update", "doctor"])
        withExtendedLifetime(brew) {}
    }

    @Test func cancelWithNothingRunningDoesNothing() async throws {
        let brew = try FakeBrew("")
        let session = makeSession(brew)

        session.cancel()

        #expect(await session.run(.doctor).succeeded)
        withExtendedLifetime(brew) {}
    }
}

extension BrewSession.Outcome {
    var succeeded: Bool {
        if case .succeeded = self { true } else { false }
    }
    var failed: Bool {
        if case .failed = self { true } else { false }
    }
    var cancelled: Bool {
        if case .cancelled = self { true } else { false }
    }
}
