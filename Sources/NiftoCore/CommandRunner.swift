// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let standardOutput: String
    public let standardError: String

    public var succeeded: Bool { exitCode == 0 }
}

public enum CommandRunner {

    public static let pipeGracePeriod: DispatchTimeInterval = .seconds(2)

    /// `interruptGracePeriod` is long: brew then puts the old version back (`install.rb:690-697`, Homebrew 7.0.21), or
    /// removes a half-installed one (`formula_installer.rb:613-614`), and a terminate would cut it short.
    public static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        interruptGracePeriod: DispatchTimeInterval = .seconds(30),
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandResult {
        try Task.checkCancellation()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let process = makeProcess(executable, arguments, environment, stdout: stdoutPipe, stderr: stderrPipe)

        let stdout = StreamCollector(onOutput: onOutput)
        let stderr = StreamCollector(onOutput: onOutput)
        let completion = Completion()

        let result: CommandResult = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion.setContinuation(continuation)

                // The pipes too, not only the exit: the end of the output may still be in them.
                let group = DispatchGroup()
                group.enter()
                group.enter()
                group.enter()

                read(stdoutPipe, into: stdout, leaving: group)
                read(stderrPipe, into: stderr, leaving: group)

                process.terminationHandler = { finished in
                    let exitCode = finished.terminationStatus
                    let deliver: @Sendable () -> Void = {
                        completion.resume(
                            with: .success(
                                CommandResult(
                                    exitCode: exitCode,
                                    standardOutput: stdout.text,
                                    standardError: stderr.text
                                )))
                    }
                    group.leave()
                    group.notify(queue: .global(), execute: deliver)
                    // A grandchild may hold a pipe open forever: do not wait for it.
                    DispatchQueue.global().asyncAfter(deadline: .now() + pipeGracePeriod) {
                        stopReading(stdoutPipe, stderrPipe)
                        deliver()
                    }
                }

                do {
                    try process.run()
                    // Cancelled between the check above and the launch: `onCancel` saw no process.
                    if Task.isCancelled { stop(process, after: interruptGracePeriod) }
                } catch {
                    stopReading(stdoutPipe, stderrPipe)
                    process.terminationHandler = nil
                    completion.resume(with: .failure(error))
                }
            }
        } onCancel: {
            stop(process, after: interruptGracePeriod)
        }

        // A process stopped because the task was cancelled is not a failure.
        try Task.checkCancellation()
        return result
    }

    private static func stop(_ process: Process, after gracePeriod: DispatchTimeInterval) {
        guard process.isRunning else { return }
        // Signals the whole process group (tried): `kill` on the pid would miss the children. Not those brew starts in
        // groups of their own (`system_command.rb:459-461`, Homebrew 7.0.21): it passes them the interrupt itself.
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + gracePeriod) {
            if process.isRunning { process.terminate() }
        }
    }

    private static func makeProcess(
        _ executable: URL, _ arguments: [String], _ environment: [String: String]?,
        stdout: Pipe, stderr: Pipe
    ) -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        return process
    }

    private static func read(_ pipe: Pipe, into collector: StreamCollector, leaving group: DispatchGroup) {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                collector.finish()
                group.leave()
            } else {
                collector.append(data)
            }
        }
    }

    private static func stopReading(_ pipes: Pipe...) {
        for pipe in pipes { pipe.fileHandleForReading.readabilityHandler = nil }
    }
}

private final class StreamCollector: Sendable {
    private struct State {
        var data = Data()
        var decoder = UTF8ChunkDecoder()
    }

    private let state = Mutex(State())
    private let onOutput: (@Sendable (String) -> Void)?

    init(onOutput: (@Sendable (String) -> Void)?) {
        self.onOutput = onOutput
    }

    func append(_ chunk: Data) {
        let text = state.withLock { state in
            state.data.append(chunk)
            return state.decoder.decode(chunk)
        }
        if !text.isEmpty { onOutput?(text) }
    }

    func finish() {
        let text = state.withLock { $0.decoder.flush() }
        if !text.isEmpty { onOutput?(text) }
    }

    var text: String {
        state.withLock { String(decoding: $0.data, as: UTF8.self) }
    }
}

private final class Completion: Sendable {
    private struct State {
        var continuation: CheckedContinuation<CommandResult, any Error>?
        var isDone = false
    }

    private let state = Mutex(State())

    func setContinuation(_ continuation: CheckedContinuation<CommandResult, any Error>) {
        state.withLock { $0.continuation = continuation }
    }

    func resume(with result: Result<CommandResult, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<CommandResult, any Error>? in
            guard !state.isDone, let continuation = state.continuation else { return nil }
            state.isDone = true
            state.continuation = nil
            return continuation
        }
        continuation?.resume(with: result)
    }
}
