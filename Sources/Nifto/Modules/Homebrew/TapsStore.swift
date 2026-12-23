// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import OSLog
import Observation

/// Homebrew's sources (taps) and what brew trusts in them, beside the Homebrew module. It only reads:
/// the commands that change them are the module's.
@Observable
final class TapsStore {

    /// What one read found.
    struct Sources: Equatable {
        let taps: [BrewTap]
        /// nil: this brew has no `trust` command.
        let trust: BrewTrustList?
        let settings: BrewEnvSettings
        /// Terminal may use another trust list than Nifto (`BrewClient.hasTwoTrustLists`).
        let hasTwoTrustLists: Bool

        /// Whether brew runs nothing from a source that is not official until the user trusts it, or one of its packages.
        var requiresTrust: Bool { trust != nil && !settings.noRequireTapTrust }

        func trust(of tap: BrewTap) -> BrewTapTrust {
            BrewTapTrust.of(tap, list: trust, trustRequired: !settings.noRequireTapTrust)
        }

        /// The source `target` is, or comes from.
        func tap(of target: BrewTrustTarget) -> BrewTap? {
            taps.first { $0.id == target.tapName.lowercased() }
        }

        /// Whether brew trusts this very target: a source as a whole, or a package by its own entry. A
        /// package trusted only through its source is not listed, nor is anything of a source that is gone.
        func lists(_ target: BrewTrustTarget) -> Bool {
            guard let tap = tap(of: target) else { return false }
            return switch target.kind {
            case .tap: tap.isTrusted
            case .formula, .cask: trust?.hasOwnEntry(target, in: tap) ?? false
            }
        }

        /// Whether the source is installed, however its name is written ("User/homebrew-repo" is "user/repo").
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
    /// The number of the read `content` comes from.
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

    /// Reads the sources. Quiet on failure: `content` says so.
    ///
    /// An answer shows unless a read started later already gave its own. So once this returns, `content` is
    /// at least as recent as the call: a command can be checked on it.
    ///
    /// Returns whether this answer changed sources already shown, or shown as unreadable. Compared as the answer
    /// takes its place, so that two reads running together do not both report the same change.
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

    /// The three brew commands at the same time.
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

    /// One more try when brew's answer is not the JSON expected.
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
