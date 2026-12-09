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

    /// The command running right now, as typed in Terminal. `nil` when none.
    private(set) var runningCommand: String?
    private(set) var errorMessage: String?
    private(set) var output = OutputLog()

    var isRunning: Bool { runningCommand != nil }

    /// The running brew process, so `cancel()` can stop it without cancelling the caller,
    /// which still reloads what the command may have changed.
    @ObservationIgnored private var current: Task<CommandResult, any Error>?
    @ObservationIgnored private lazy var outputCoalescer = OutputCoalescer { [weak self] text in
        self?.output.append(text)
    }

    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")

    init(client: BrewClient) {
        self.client = client
    }

    /// Runs the command, streaming its output, unless another one is running: then it is
    /// refused, not queued (a destructive action firing minutes later would be a trap).
    func run(_ write: BrewWrite) async -> Outcome {
        guard current == nil else {
            errorMessage = String(localized: "Another Homebrew command is running. Wait for it to finish.")
            return .refused
        }
        let command = write.commandLine
        errorMessage = nil
        output.append("\n$ \(command)\n")

        let client = client
        let coalescer = outputCoalescer
        let task = Task {
            try await client.run(write.arguments, acceptedExitCodes: write.acceptedExitCodes) { chunk in
                coalescer.add(chunk)
            }
        }
        current = task
        runningCommand = command
        defer {
            outputCoalescer.flush()
            current = nil
            runningCommand = nil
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

    /// Stops the running command, if any. The caller's task goes on.
    func cancel() {
        current?.cancel()
    }

    func clearOutput() {
        output.clear()
    }

    func dismissError() {
        errorMessage = nil
    }

    /// Shows an error in the module's banner, explained when it is a known one. Also used for
    /// errors of reads, so the screen has a single place for them.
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
            String(localized: "Other installed packages depend on this one, so it was not removed.")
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
