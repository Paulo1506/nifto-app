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

    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")

    init(client: BrewClient) {
        self.client = client
    }

    /// Runs the command, streaming its output, unless another one is running on the same brew,
    /// from any session: then it is refused, not queued (a destructive action firing minutes
    /// later would be a trap).
    func run(_ write: BrewWrite) async -> Outcome {
        guard !Self.busyInstallations.contains(client.executable) else {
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
        state = .running(write)
        Self.busyInstallations.insert(client.executable)
        defer {
            outputCoalescer.flush()
            current = nil
            state = .idle
            // `task.value` returns once brew has ended, cancelled or not.
            Self.busyInstallations.remove(client.executable)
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
