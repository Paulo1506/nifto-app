// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("BrewSession, background", .serialized, .timeLimit(.minutes(1)))
struct BrewSessionBackgroundTests {

    private func makeSession(_ brew: FakeBrew) -> BrewSession {
        BrewSession(client: BrewClient(executable: brew.url))
    }

    private func startCheck(
        on session: BrewSession, brew: FakeBrew, timeLimit: Duration = .seconds(60),
        until calls: [String] = ["update"]
    ) async throws -> Task<BrewSession.BackgroundOutcome, Never> {
        let task = Task { await session.runInBackground(.update, timeLimit: timeLimit) }
        try #require(try await waitUntil { brew.calls == calls })
        return task
    }

    @Test func aBackgroundRunLeavesNoTrace() async throws {
        let brew = try FakeBrew("echo 'Already up-to-date.'")
        let session = makeSession(brew)

        let outcome = await session.runInBackground(.update, timeLimit: .seconds(60))

        guard case .succeeded(let result) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(result.standardOutput == "Already up-to-date.\n")
        #expect(session.output.isEmpty)
        #expect(session.errorMessage == nil)
        #expect(session.backgroundState == .idle)
        #expect(await session.run(.doctor).succeeded)
        withExtendedLifetime(brew) {}
    }

    @Test func aBackgroundRunIsNotTheUsersCommand() async throws {
        let brew = try FakeBrew(Self.slowUpdate)
        let session = makeSession(brew)

        let check = try await startCheck(on: session, brew: brew)

        #expect(session.backgroundState == .checking)
        #expect(!session.isRunning)
        await session.stopBackground()
        _ = await check.value
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedCheckSaysWhy() async throws {
        let brew = try FakeBrew("echo 'fatal: Could not resolve host: github.com' >&2; exit 1")
        let session = makeSession(brew)

        let outcome = await session.runInBackground(.update, timeLimit: .seconds(60))

        #expect(outcome.failure?.reason == .offline)
        #expect(outcome.failure?.lastLines == ["fatal: Could not resolve host: github.com"])
        #expect(session.output.isEmpty)
        #expect(session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aUserCommandStopsTheCheckFirst() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.updateSlowToStop(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, until: ["update", "ready"])

        let user = Task { await session.run(try .upgrade(["wget"], kind: .formula)) }
        try #require(try await waitUntil { session.backgroundState == .stopping })
        #expect(session.isRunning)
        #expect(try await !waitUntil(attempts: 30) { brew.calls.count > 2 })

        try FileManager.default.removeItem(at: gate)
        #expect(try await user.value.succeeded)
        #expect(await check.value.isPreempted)
        #expect(brew.calls == ["update", "ready", "end", "upgrade --formula wget"])
        #expect(session.backgroundState == .idle)
        #expect(!session.isRunning)
        withExtendedLifetime(brew) {}
    }

    @Test func onlyOneCommandWaitsForTheCheckToStop() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.updateSlowToStop(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, until: ["update", "ready"])

        let first = Task { await session.run(.doctor) }
        try #require(try await waitUntil { session.isRunning })
        let second = await session.run(.cleanup(pruneAllCache: false))
        try FileManager.default.removeItem(at: gate)

        #expect(!second.didRun)
        #expect(session.errorMessage?.contains("Another Homebrew command") == true)
        #expect(await first.value.succeeded)
        _ = await check.value
        #expect(brew.calls == ["update", "ready", "end", "doctor"])
        withExtendedLifetime(brew) {}
    }

    /// The check ends while the user's command goes on: brew stays busy for the session of a module turned on again.
    @Test func theUsersCommandKeepsBrewAfterTheCheck() async throws {
        let brew = try FakeBrew("exec sleep 30")
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        let user = Task { await session.run(.doctor) }
        #expect(await check.value.isPreempted)
        try #require(try await waitUntil { brew.calls == ["update", "doctor"] })
        let otherSession = await makeSession(brew).runInBackground(.update, timeLimit: .seconds(1))

        #expect(otherSession.isSkipped)
        session.cancel()
        #expect(await user.value.cancelled)
        withExtendedLifetime(brew) {}
    }

    @Test func aWaitingCommandCanBeStopped() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.updateSlowToStop(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, until: ["update", "ready"])

        let user = Task { await session.run(.doctor) }
        try #require(try await waitUntil { session.isRunning })
        session.cancel()
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.cancelled)
        #expect(await check.value.isPreempted)
        #expect(brew.calls == ["update", "ready", "end"])
        #expect(await session.run(.doctor).succeeded)
        withExtendedLifetime(brew) {}
    }

    @Test func aUserUpdateJoinsTheCheck() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.gatedUpdate(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        let user = Task { await session.run(.update) }
        try #require(try await waitUntil { session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.succeeded)
        #expect(await check.value.succeeded)
        #expect(brew.calls == ["update"])
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedUpdateWritesInTheOutput() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(
            """
            i=1; while [ $i -le 300 ]; do echo "line $i"; i=$((i+1)); done; printf '50%%\\r'
            echo ready >> "$0.calls"
            \(BrewScript.wait(for: gate))
            printf '60%%\\r\\nError: Failed to download\\n'; exit 1
            """)
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, until: ["update", "ready"])
        try await Task.sleep(for: .milliseconds(200))

        let user = Task { (outcome: await session.run(.update), output: session.output.text) }
        try #require(try await waitUntil { session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)
        let result = await user.value

        #expect(result.outcome.failed)
        let lines = ["", "$ brew update"] + (1...300).map { "line \($0)" } + ["60%", "Error: Failed to download"]
        #expect(result.output == lines.joined(separator: "\n"))
        #expect(session.errorMessage?.contains("code 1") == true)
        #expect(await check.value.failure?.reason == .other)
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedUpdateHasNoTimeLimit() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.gatedUpdate(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, timeLimit: .seconds(2))

        let user = Task { await session.run(.update) }
        try #require(try await waitUntil { session.runningWrite == .update })
        await session.stopBackground()
        try await Task.sleep(for: .milliseconds(2_200))
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.succeeded)
        #expect(await check.value.succeeded)
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedUpdateOutlivesTheCallerOfTheCheck() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.gatedUpdate(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        let user = Task { await session.run(.update) }
        try #require(try await waitUntil { session.runningWrite == .update })
        check.cancel()
        try await Task.sleep(for: .milliseconds(200))
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.succeeded)
        #expect(await check.value.succeeded)
        withExtendedLifetime(brew) {}
    }

    @Test func anUpdateDoesNotJoinACheckThatIsStopping() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew("[ $(grep -c update \"$0.calls\") -gt 1 ] && exit 0; " + Self.updateSlowToStop(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew, until: ["update", "ready"])

        check.cancel()
        try #require(try await waitUntil { session.backgroundState == .stopping })

        let user = Task { await session.run(.update) }
        try #require(try await waitUntil { session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.succeeded)
        #expect(await check.value.isStopped)
        #expect(brew.calls == ["update", "ready", "end", "update"])
        withExtendedLifetime(brew) {}
    }

    @Test func aSecondUpdateRunsAgainAfterAJoinedOne() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(Self.gatedUpdate(gate))
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        let user = Task {
            _ = await session.run(.update)
            return await session.run(.update)
        }
        try #require(try await waitUntil { session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)

        #expect(await user.value.succeeded)
        _ = await check.value
        #expect(brew.calls == ["update", "update"])
        withExtendedLifetime(brew) {}
    }

    @Test func aJoinedUpdateFreesBrewOnce() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let nextGate = try makeGate()
        defer { try? FileManager.default.removeItem(at: nextGate) }
        let brew = try FakeBrew(
            "if [ \"$1\" != update ]; then \(BrewScript.wait(for: nextGate)); exit 0; fi; " + Self.gatedUpdate(gate))
        let session = makeSession(brew)
        let (otherSession, thirdSession) = (makeSession(brew), makeSession(brew))
        let check = try await startCheck(on: session, brew: brew)

        let other = Task {
            _ = await session.run(.update)
            return await otherSession.run(.doctor)
        }
        try #require(try await waitUntil { session.runningWrite == .update })
        try FileManager.default.removeItem(at: gate)
        _ = await check.value
        let third = Task { await thirdSession.run(.cleanup(pruneAllCache: false)) }
        try #require(
            try await waitUntil {
                [otherSession, thirdSession].allSatisfy { $0.isRunning || $0.errorMessage != nil }
            })
        try FileManager.default.removeItem(at: nextGate)

        #expect(await other.value.didRun != third.value.didRun)
        withExtendedLifetime(brew) {}
    }

    @Test func stoppingAJoinedUpdateIsTheUsersChoice() async throws {
        let brew = try FakeBrew(Self.slowUpdate)
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        let user = Task { await session.run(.update) }
        try #require(try await waitUntil { session.runningWrite == .update })
        session.cancel()

        #expect(await user.value.cancelled)
        #expect(await check.value.isPreempted)
        #expect(session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// From this session or from the one of a module turned off and on again.
    @Test func aBusyBrewIsSkippedNotQueued() async throws {
        let brew = try FakeBrew("exec sleep 30")
        let session = makeSession(brew)
        let user = Task { await session.run(.doctor) }
        try #require(try await waitUntil { !brew.calls.isEmpty })

        let sameSession = await session.runInBackground(.update, timeLimit: .seconds(60))
        let otherSession = await makeSession(brew).runInBackground(.update, timeLimit: .seconds(60))

        #expect(sameSession.isSkipped)
        #expect(otherSession.isSkipped)
        #expect(brew.calls == ["doctor"])
        session.cancel()
        _ = await user.value
        withExtendedLifetime(brew) {}
    }

    @Test func aSlowCheckStopsItself() async throws {
        let brew = try FakeBrew(Self.slowUpdate)
        let session = makeSession(brew)

        let outcome = await session.runInBackground(.update, timeLimit: .seconds(2))

        #expect(outcome.failure?.reason == .timedOut)
        #expect(outcome.failure?.lastLines == ["Updating Homebrew"])
        #expect(session.backgroundState == .idle)
        withExtendedLifetime(brew) {}
    }

    @Test func turningOffStopsTheCheck() async throws {
        let brew = try FakeBrew(Self.slowUpdate)
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)

        await session.stopBackground()

        #expect(await check.value.isStopped)
        #expect(session.errorMessage == nil)
        #expect(await session.run(.doctor).succeeded)
        withExtendedLifetime(brew) {}
    }

    @Test func cancellingTheCallerStopsTheCheck() async throws {
        let brew = try FakeBrew(Self.slowUpdate)
        let session = makeSession(brew)
        let check = try await startCheck(on: session, brew: brew)
        let clock = ContinuousClock.now

        check.cancel()

        #expect(await check.value.isStopped)
        #expect(ContinuousClock.now - clock < .seconds(5))
        withExtendedLifetime(brew) {}
    }
}

extension BrewSessionBackgroundTests {

    /// `update` prints a line, then waits until it is interrupted; the other commands end at once.
    private static let slowUpdate = "if [ \"$1\" = update ]; then echo 'Updating Homebrew'; exec sleep 30; fi"

    /// Interrupted, `update` stops only once this file goes; the other commands end at once.
    private static func updateSlowToStop(_ gate: URL) -> String {
        "if [ \"$1\" = update ]; then trap '\(BrewScript.wait(for: gate)); echo end >> \"$0.calls\"; exit 130' INT; "
            + "echo ready >> \"$0.calls\"; i=0; while [ $i -lt 200 ]; do sleep 0.05; i=$((i+1)); done; fi"
    }

    /// `update` prints a line, waits for this file to go, prints another line, then ends with this exit code.
    private static func gatedUpdate(_ gate: URL, exit code: Int = 0) -> String {
        """
        echo 'Updating Homebrew'
        \(BrewScript.wait(for: gate))
        echo 'Error: Failed to download'; exit \(code)
        """
    }
}

extension BrewSession.BackgroundOutcome {
    fileprivate var succeeded: Bool {
        if case .succeeded = self { true } else { false }
    }
    fileprivate var failure: BrewCheckFailure? {
        if case .failed(let failure) = self { failure } else { nil }
    }
    fileprivate var isSkipped: Bool {
        if case .skippedBusy = self { true } else { false }
    }
    fileprivate var isPreempted: Bool {
        if case .preempted = self { true } else { false }
    }
    fileprivate var isStopped: Bool {
        if case .stopped = self { true } else { false }
    }
}
