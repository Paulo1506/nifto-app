// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog
import Observation

@Observable
final class TapsStore {

    struct Sources: Equatable {
        let taps: [BrewTap]
        /// nil: this brew has no `trust` command.
        let trust: BrewTrustList?
        let settings: BrewEnvSettings
        /// Terminal may use another trust list than Nifto.
        let hasTwoTrustLists: Bool

        var requiresTrust: Bool { trust != nil && !settings.noRequireTapTrust }

        func trust(of tap: BrewTap) -> BrewTapTrust {
            BrewTapTrust.of(tap, list: trust, trustRequired: !settings.noRequireTapTrust)
        }

        func tap(of target: BrewTrustTarget) -> BrewTap? {
            taps.first { $0.id == target.tapName.lowercased() }
        }

        /// A package trusted only through its source is not listed, nor is anything of a source that is gone.
        func lists(_ target: BrewTrustTarget) -> Bool {
            guard let tap = tap(of: target) else { return false }
            return switch target.kind {
            case .tap: tap.isTrusted
            case .formula, .cask: trust?.hasOwnEntry(target, in: tap) ?? false
            }
        }

        func contains(source name: String) -> Bool {
            let name = BrewTapName.canonical(name)
            return taps.contains { BrewTapName.canonical($0.name) == name }
        }
    }

    enum Content: Equatable {
        case notRead
        case read(Sources)
        /// With the first line of brew's error, empty when it gave none.
        case unreadable(String)
    }

    private(set) var content = Content.notRead
    private var readsRunning = 0
    @ObservationIgnored private var readsStarted = 0
    @ObservationIgnored private var shownRead = 0

    private let client: BrewClient
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "homebrew")

    init(client: BrewClient) {
        self.client = client
    }

    var isReading: Bool { readsRunning > 0 }

    /// Something asked for the sources, even if the answer is not there yet: from then on, they are read
    /// again after each command that may change them.
    var wasRead: Bool { readsStarted > 0 }

    var sources: Sources? {
        if case .read(let sources) = content { sources } else { nil }
    }

    /// An answer shows unless a read started later already gave its own. So once this returns, `content` is at least as
    /// recent as the call: a command can be checked on it.
    ///
    /// Compared as the answer takes its place, so that two reads running together do not both report the same change.
    @discardableResult
    func read() async -> Bool {
        readsStarted += 1
        let read = readsStarted
        readsRunning += 1
        defer { readsRunning -= 1 }

        let answer: Content
        do {
            answer = .read(try await readSources())
        } catch {
            answer = .unreadable(Self.reason(for: error))
        }
        // A module turned off writes nothing.
        guard !Task.isCancelled, read > shownRead else { return false }
        shownRead = read
        let before = content
        content = answer
        return before != .notRead && sources != nil && content != before
    }

    private func readSources() async throws -> Sources {
        let client = client
        async let taps = Self.readAgainIfUnclear { try await client.taps() }
        async let trust = Self.readAgainIfUnclear { try await client.trustList() }
        async let settings = settings()
        let hasTwoTrustLists = BrewClient.hasTwoTrustLists(
            home: FileManager.default.homeDirectoryForCurrentUser, environment: client.environment,
            fileExists: { FileManager.default.fileExists(atPath: $0) })
        return try await Sources(
            taps: taps, trust: trust, settings: settings, hasTwoTrustLists: hasTwoTrustLists)
    }

    private static func readAgainIfUnclear<Answer: Sendable>(
        _ read: @Sendable () async throws -> Answer
    ) async throws -> Answer {
        do {
            return try await read()
        } catch is BrewParser.ParseError {
            return try await read()
        }
    }

    /// Secondary: without them, the sources show as if the user had set nothing.
    private func settings() async -> BrewEnvSettings {
        do {
            return try await client.envSettings()
        } catch is CancellationError {
            return .none
        } catch {
            // The error text can hold paths and the user name: private in the system log.
            Self.logger.error("brew config: \(String(describing: error), privacy: .private)")
            return .none
        }
    }

    private static func reason(for error: any Error) -> String {
        guard case BrewError.commandFailed(_, let errorOutput, _) = error,
            let reason = BrewParser.errorReason(from: errorOutput)
        else { return "" }
        return reason.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }
}
