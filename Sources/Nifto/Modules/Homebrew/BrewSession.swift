// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog
import Observation

/// The one gate for the brew commands the user follows live: one at a time, one output log,
/// one error message, one way to stop the running command.
///
/// A thin gate: it knows nothing about packages or lists and calls nobody back. The caller
/// runs a `BrewWrite`, gets its `Outcome`, and reloads what the write changed. Reads
/// (`brew info`, `brew outdated`…) do not go through it: brew's locks are per package, so
/// they stay allowed while a command runs.
///
/// One command may also run in the background, without a trace on screen. The user never waits
/// behind it: their command stops it first, or takes it over when it is the same one.
@Observable
final class BrewSession {

    /// How a command ended.
    enum Outcome {
        case succeeded(CommandResult)
        /// brew failed; the error is in `errorMessage`.
        case failed
        /// Stopped by `cancel()` or by cancelling the caller's task. Not an error.
        case cancelled
        /// Not started: another command was running. Nothing changed.
        case refused

        /// brew may have started, so it may have changed something, even if it did not finish.
        var didRun: Bool {
            if case .refused = self { false } else { true }
        }
    }

    private let client: BrewClient

    /// The brew installations running a command, across every session. Turning the module off
    /// and on again gives a new session while the old one's brew may still be cleaning up after
    /// the interrupt (up to 30 s): the new session must not start a command meanwhile.
    private static var busyInstallations: Set<URL> = []

    enum State {
        case idle
        case running(BrewWrite)
        /// A stop was asked and brew has not ended yet: it may take a few seconds to clean up.
        case stopping(BrewWrite)
    }

    private(set) var state = State.idle
    private(set) var errorMessage: String?
    private(set) var output = OutputLog()

    /// The command running right now, stopping or not. `nil` when none.
    var runningWrite: BrewWrite? {
        switch state {
        case .idle: nil
        case .running(let write), .stopping(let write): write
        }
    }

    var isRunning: Bool { runningWrite != nil }

    var isStopping: Bool {
        if case .stopping = state { true } else { false }
    }

    /// The running command, as typed in Terminal.
    var runningCommand: String? { runningWrite?.commandLine }

    /// The running brew process, so `cancel()` can stop it without cancelling the caller,
    /// which still reloads what the command may have changed.
    @ObservationIgnored private var current: Task<CommandResult, any Error>?
    @ObservationIgnored private lazy var outputCoalescer = OutputCoalescer { [weak self] text in
        self?.output.append(text)
    }

    /// The command running in the background. `nil` when none.
    private var background: BackgroundRun?
    /// Its output, not shown: its end explains a failure, and all of it goes to `output` when the user joins.
    @ObservationIgnored private var backgroundLog = OutputLog()

    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")
    private static let backgroundLogger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew.check")

    init(client: BrewClient) {
        self.client = client
    }

    /// Runs the command, streaming its output, unless another one is running on the same brew,
    /// from any session: then it is refused, not queued (a destructive action firing minutes
    /// later would be a trap). This session's background command does not count: it is stopped first,
    /// or joined when it is the same.
    func run(_ write: BrewWrite) async -> Outcome {
        let isBusy = background == nil ? Self.busyInstallations.contains(client.executable) : isRunning
        guard !isBusy else {
            errorMessage = String(localized: "Another Homebrew command is running. Wait for it to finish.")
            return .refused
        }
        let command = write.commandLine
        errorMessage = nil
        output.append("\n$ \(command)\n")

        let task = joinBackground(write) ?? start(write)
        current = task
        state = .running(write)
        Self.busyInstallations.insert(client.executable)
        defer {
            outputCoalescer.flush()
            // A joined command: its last lines are in the panel before the caller goes on, whichever task wakes first.
            background?.coalescer.flush()
            current = nil
            state = .idle
            // `task.value` returns once brew has ended, cancelled or not. A joined command has two callers: the last
            // one to end frees brew.
            if background == nil { Self.busyInstallations.remove(client.executable) }
        }

        do {
            // Cancelling the caller (the module turned off) stops brew too.
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            return .succeeded(result)
        } catch is CancellationError {
            return .cancelled
        } catch {
            report(error)
            return .failed
        }
    }

    /// Starts brew, once the background command has ended.
    private func start(_ write: BrewWrite) -> Task<CommandResult, any Error> {
        stopBackground(because: .userCommand)
        let previous = background?.task
        let client = client
        let coalescer = outputCoalescer
        return Task {
            _ = await previous?.result
            // Stopped during the wait, it throws without starting brew.
            return try await client.run(write.arguments, acceptedExitCodes: write.acceptedExitCodes) { chunk in
                coalescer.add(chunk)
            }
        }
    }

    /// Stops the running command, if any, as Ctrl+C would: brew gets a chance to stop
    /// cleanly. The caller's task goes on, and gets `.cancelled` once brew has ended.
    func cancel() {
        guard let current, case .running(let write) = state else { return }
        state = .stopping(write)
        current.cancel()
    }

    func clearOutput() {
        output.clear()
    }

    /// Shows a message in the banner: a command that ended well but did not do what was asked.
    func show(_ message: String) {
        errorMessage = message
    }

    func dismissError() {
        errorMessage = nil
    }

    /// Shows the error of a read: `message`, then brew's reason. The output panel only holds the commands `run`
    /// started, so it must not be named here.
    func reportRead(
        _ error: any Error, _ message: String = String(localized: "Nifto could not get this information from Homebrew.")
    ) {
        report(error)
        guard case BrewError.commandFailed(_, let errorOutput, _) = error else { return }
        errorMessage = [message, BrewParser.errorReason(from: errorOutput)].compactMap(\.self).joined(separator: "\n")
    }

    /// Shows an error in the module's banner, explained when it is a known one.
    func report(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        // The error text can hold paths and the user name: private in the system log.
        Self.logger.error("\(type(of: error), privacy: .public): \(String(describing: error), privacy: .private)")
        errorMessage = Self.message(for: error)
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case BrewError.commandFailed(_, _, .needsAdministratorPassword?):
            String(
                localized: "This package needs your administrator password. Run the command shown below in Terminal.")
        case BrewError.commandFailed(_, _, .requiredByOtherPackages?):
            String(
                localized:
                    "Packages that other installed packages depend on were not removed. The output below names them.")
        case BrewError.commandFailed(_, _, .notFound?):
            String(localized: "No package with this name was found.")
        case BrewError.commandFailed(let code, _, nil):
            String(localized: "The command failed (code \(code)). Details are in the output below.")
        case BrewError.invalidInput:
            String(localized: "This name contains characters Homebrew does not accept.")
        case is BrewParser.ParseError:
            String(localized: "Homebrew returned an unexpected answer. Try again, or run brew doctor.")
        default:
            error.localizedDescription
        }
    }
}

// MARK: - Background

/// Same file, so it keeps access to the private state.
extension BrewSession {

    enum BackgroundState: Equatable { case idle, checking, stopping }

    /// How a background command ended.
    enum BackgroundOutcome {
        case succeeded(CommandResult)
        case failed(BrewCheckFailure)
        /// Not started: brew was busy.
        case skippedBusy
        /// Stopped by the user, who started another command, or stopped once they had joined it.
        case preempted
        /// Stopped by `stopBackground()` or by cancelling the caller's task.
        case stopped
    }

    fileprivate struct BackgroundRun {
        enum StopCause { case timeLimit, userCommand, request }

        let write: BrewWrite
        let task: Task<CommandResult, any Error>
        let coalescer: OutputCoalescer
        /// `nil` while nobody asked to stop it.
        var stopCause: StopCause?
        /// The user asked for the same command: it is theirs from then on.
        var isJoined = false
    }

    var backgroundState: BackgroundState {
        guard let background else { return .idle }
        return background.stopCause == nil ? .checking : .stopping
    }

    /// Runs the command without showing it: neither its output nor its failure is on screen. Skipped, not queued,
    /// when brew is busy; stopped after `timeLimit`.
    func runInBackground(_ write: BrewWrite, timeLimit: Duration) async -> BackgroundOutcome {
        guard background == nil, !Self.busyInstallations.contains(client.executable) else { return .skippedBusy }

        let client = client
        let coalescer = OutputCoalescer { [weak self] text in self?.receiveInBackground(text) }
        let task = Task {
            try await client.run(write.arguments, acceptedExitCodes: write.acceptedExitCodes) { chunk in
                coalescer.add(chunk)
            }
        }
        backgroundLog.clear()
        background = BackgroundRun(write: write, task: task, coalescer: coalescer)
        Self.busyInstallations.insert(client.executable)
        let limit = Task { [weak self] in
            try await Task.sleep(for: timeLimit)
            self?.stopBackground(because: .timeLimit)
        }
        defer {
            limit.cancel()
            background = nil
            // A command of the user that waited for this one, or joined it, now holds brew.
            if !isRunning { Self.busyInstallations.remove(client.executable) }
        }

        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            // Not `task.cancel()`: the command may be the user's by now.
            Task { @MainActor in self.stopBackground(because: .request) }
        }
        coalescer.flush()
        return backgroundOutcome(of: result)
    }

    /// Stops the background command and returns once brew has ended. A command the user joined goes on.
    func stopBackground() async {
        guard let background, !background.isJoined else { return }
        stopBackground(because: .request)
        _ = await background.task.result
    }

    /// The first cause stays: a check already stopping does not change its reason.
    private func stopBackground(because cause: BackgroundRun.StopCause) {
        guard let background, !background.isJoined, background.stopCause == nil else { return }
        self.background?.stopCause = cause
        background.task.cancel()
    }

    /// The background command, taken over by the user who asks for the same one: its output so far goes to the panel, and
    /// the rest follows. `nil` when there is none, or when it is stopping or already joined.
    private func joinBackground(_ write: BrewWrite) -> Task<CommandResult, any Error>? {
        guard let background, background.write == write, background.stopCause == nil, !background.isJoined else {
            return nil
        }
        background.coalescer.flush()
        output.append(backgroundLog)
        self.background?.isJoined = true
        return background.task
    }

    private func receiveInBackground(_ text: String) {
        // brew's text can hold paths and the user name: private in the system log.
        Self.backgroundLogger.info("\(text, privacy: .private)")
        backgroundLog.append(text)
        if background?.isJoined == true { output.append(text) }
    }

    private func backgroundOutcome(of result: Result<CommandResult, any Error>) -> BackgroundOutcome {
        let text = backgroundLog.text
        let reason: BrewCheckFailure.Reason
        switch result {
        case .success(let result):
            return .succeeded(result)
        case .failure(is CancellationError):
            switch background?.stopCause {
            case .timeLimit: reason = .timedOut
            case .userCommand: return .preempted
            case .request: return .stopped
            // A joined command, stopped by the user or with the module turned off.
            case nil: return .preempted
            }
        case .failure(let error):
            Self.backgroundLogger.error("\(String(describing: error), privacy: .private)")
            reason = BrewCheckFailure.reason(in: text)
        }
        return .failed(BrewCheckFailure(reason: reason, date: .now, lastLines: BrewCheckFailure.lastLines(of: text)))
    }
}
