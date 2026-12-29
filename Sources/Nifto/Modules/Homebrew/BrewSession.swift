// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog
import Observation

/// Reads do not go through it: brew's locks are per package (Homebrew 7.0.21), so they stay allowed while a command
/// runs.
@Observable
final class BrewSession {

    enum Outcome {
        case succeeded(CommandResult)
        case failed(BrewCheckFailure)
        case cancelled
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
        case stopping(BrewWrite)
    }

    /// The reads made again without the user asking: their failure must not come back each time it was closed.
    enum RepeatedRead {
        case packages, updates

        fileprivate var failure: String {
            switch self {
            case .packages: BrewSession.readFailure
            case .updates: String(localized: "Nifto could not read the list of updates from Homebrew.")
            }
        }
    }

    private static var readFailure: String {
        String(localized: "Nifto could not get this information from Homebrew.")
    }

    private struct Banner {
        let message: String
        var read: RepeatedRead?
    }

    private(set) var state = State.idle
    private var banner: Banner?
    @ObservationIgnored private var closedFailures: [RepeatedRead: String] = [:]
    var errorMessage: String? { banner?.message }
    private(set) var output = OutputLog()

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

    var runningCommand: String? { runningWrite?.commandLine }

    /// The running brew process, so `cancel()` can stop it without cancelling the caller,
    /// which still reloads what the command may have changed.
    @ObservationIgnored private var current: Task<CommandResult, any Error>?
    @ObservationIgnored private lazy var outputCoalescer = OutputCoalescer { [weak self] text in
        self?.receive(text)
    }
    @ObservationIgnored private var commandLog = OutputLog()

    private var background: BackgroundRun?
    @ObservationIgnored private var backgroundLog = OutputLog()
    @ObservationIgnored private(set) var wasLastBackgroundJoined = false

    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")
    private static let backgroundLogger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew.check")

    init(client: BrewClient) {
        self.client = client
    }

    /// Refused when another command runs, not queued: a destructive action firing minutes later would be a trap. This
    /// session's background command does not count: it is stopped first, or joined when it is the same.
    func run(_ write: BrewWrite) async -> Outcome {
        let isBusy = background == nil ? Self.busyInstallations.contains(client.executable) : isRunning
        guard !isBusy else {
            show(String(localized: "Another Homebrew command is running. Wait for it to finish."))
            return .refused
        }
        let command = write.commandLine
        banner = nil
        output.append("\n$ \(command)\n")
        commandLog.clear()

        let task = joinBackground(write) ?? start(write)
        current = task
        state = .running(write)
        Self.busyInstallations.insert(client.executable)
        defer {
            current = nil
            state = .idle
            // `task.result` returns once brew has ended, cancelled or not. A joined command has two callers: the last
            // one to end frees brew.
            if background == nil { Self.busyInstallations.remove(client.executable) }
        }

        // Cancelling the caller (the module turned off) stops brew too.
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        outputCoalescer.flush()
        // A joined command: its last lines are in the panel before the caller goes on, whichever task wakes first.
        background?.coalescer.flush()

        switch result {
        case .success(let result):
            return .succeeded(result)
        case .failure(is CancellationError):
            return .cancelled
        case .failure(let error):
            report(error)
            return .failed(BrewCheckFailure(output: commandLog.text, date: .now))
        }
    }

    private func receive(_ text: String) {
        output.append(text)
        commandLog.append(text)
    }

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

    func cancel() {
        guard let current, case .running(let write) = state else { return }
        state = .stopping(write)
        current.cancel()
    }

    func clearOutput() {
        output.clear()
    }

    func show(_ message: String) {
        banner = Banner(message: message)
    }

    func dismissError() {
        if let banner, let read = banner.read { closedFailures[read] = banner.message }
        banner = nil
    }

    /// The output panel only holds the commands `run` started, so it must not be named here.
    func reportRead(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        log(error)
        show(Self.message(forRead: error, Self.readFailure))
    }

    func reportRepeatedRead(_ read: RepeatedRead, _ error: any Error) {
        guard !(error is CancellationError) else { return }
        log(error)
        let text = Self.message(forRead: error, read.failure)
        guard closedFailures[read] != text else { return }
        closedFailures[read] = nil
        guard banner == nil || banner?.read == read else { return }
        banner = Banner(message: text, read: read)
    }

    func noteSuccess(of read: RepeatedRead) {
        closedFailures[read] = nil
        removeFailure(of: read)
    }

    func removeFailure(of read: RepeatedRead) {
        if banner?.read == read { banner = nil }
    }

    func report(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        log(error)
        show(Self.message(for: error))
    }

    private func log(_ error: any Error) {
        // The error text can hold paths and the user name: private in the system log.
        Self.logger.error("\(type(of: error), privacy: .public): \(String(describing: error), privacy: .private)")
    }

    private static func message(forRead error: any Error, _ failure: String) -> String {
        let reason: String?
        switch error {
        case BrewError.commandFailed(_, let errorOutput, _): reason = BrewParser.errorReason(from: errorOutput)
        case BrewError.timedOut: reason = message(for: error)
        default: return message(for: error)
        }
        return [failure, reason].compactMap(\.self).joined(separator: "\n")
    }

    static func message(for error: any Error) -> String {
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
        case BrewError.timedOut:
            String(localized: "Homebrew did not answer in time.")
        case is BrewParser.ParseError:
            String(localized: "Homebrew returned an unexpected answer. Try again, or run brew doctor.")
        default:
            error.localizedDescription
        }
    }
}

// MARK: - Background

extension BrewSession {

    enum BackgroundState: Equatable { case idle, checking, stopping }

    enum BackgroundOutcome {
        case succeeded(CommandResult)
        case failed(BrewCheckFailure)
        case skippedBusy
        case preempted
        case stopped
    }

    fileprivate struct BackgroundRun {
        enum StopCause { case timeLimit, userCommand, request }

        let write: BrewWrite
        let task: Task<CommandResult, any Error>
        let coalescer: OutputCoalescer
        var stopCause: StopCause?
        var isJoined = false
    }

    var backgroundState: BackgroundState {
        guard let background else { return .idle }
        return background.stopCause == nil ? .checking : .stopping
    }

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
            wasLastBackgroundJoined = background?.isJoined == true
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

    private func joinBackground(_ write: BrewWrite) -> Task<CommandResult, any Error>? {
        guard let background, background.write == write, background.stopCause == nil, !background.isJoined else {
            return nil
        }
        background.coalescer.flush()
        output.append(backgroundLog)
        commandLog.append(backgroundLog)
        self.background?.isJoined = true
        return background.task
    }

    private func receiveInBackground(_ text: String) {
        // brew's text can hold paths and the user name: private in the system log.
        Self.backgroundLogger.info("\(text, privacy: .private)")
        backgroundLog.append(text)
        if background?.isJoined == true { receive(text) }
    }

    private func backgroundOutcome(of result: Result<CommandResult, any Error>) -> BackgroundOutcome {
        let knownReason: BrewCheckFailure.Reason?
        switch result {
        case .success(let result):
            return .succeeded(result)
        case .failure(is CancellationError):
            switch background?.stopCause {
            case .timeLimit: knownReason = .timedOut
            case .userCommand: return .preempted
            case .request: return .stopped
            // A joined command, stopped by the user or with the module turned off.
            case nil: return .preempted
            }
        case .failure(let error):
            Self.backgroundLogger.error("\(String(describing: error), privacy: .private)")
            knownReason = nil
        }
        return .failed(BrewCheckFailure(knownReason, output: backgroundLog.text, date: .now))
    }
}
