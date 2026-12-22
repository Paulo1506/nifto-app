// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Reading the sources: what is kept, and which read wins.
@MainActor
@Suite("Homebrew sources, reading", .serialized, .timeLimit(.minutes(1)))
struct TapsStoreTests {

    // MARK: Reading

    @Test func readsTheSources() async throws {
        let brew = try SourcesBrew()
        try brew.answer("config", "HOMEBREW_NO_REQUIRE_TAP_TRUST: set")
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        #expect(Set(brew.fake.calls) == ["tap-info --json --installed", "trust --json=v1", "config"])
        #expect(brew.fake.calls.count == 3)
        let sources = try #require(module.taps.sources)
        #expect(sources.taps.map(\.name) == ["getsentry/tools"])
        #expect(sources.trust?.formulae == ["getsentry/tools/sentry-cli"])
        #expect(sources.settings.noRequireTapTrust)
        #expect(sources.trust(of: sources.taps[0]) == .notRequired)
        #expect(!module.taps.isReading)
        withExtendedLifetime(brew) {}
    }

    @Test func trustFollowsBrewsListAndSettings() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        let sources = try #require(module.taps.sources)
        #expect(sources.trust(of: sources.taps[0]) == .some(1))
        withExtendedLifetime(brew) {}
    }

    @Test func aBrewWithoutTheTrustCommandHasNoTrust() async throws {
        let brew = try SourcesBrew()
        try brew.fail("trust", "Error: Invalid usage: Unknown command: brew trust")
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        let sources = try #require(module.taps.sources)
        #expect(sources.trust == nil)
        #expect(sources.trust(of: sources.taps[0]) == .notAvailable)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["taps", "trust"])
    func readsOnceMoreWhenBrewsAnswerIsNotJSON(_ answer: String) async throws {
        let command = answer == "taps" ? "tap-info --json --installed" : "trust --json=v1"
        let brew = try SourcesBrew()
        try brew.answer("\(answer).1", "not JSON")
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        #expect(module.taps.sources?.taps.map(\.name) == ["getsentry/tools"])
        #expect(brew.fake.calls.count { $0 == command } == 2)

        try brew.answer(answer, "not JSON")
        module.readSources()
        await module.waitUntilIdle()

        #expect(module.taps.unreadableReason?.isEmpty == true)
        #expect(brew.fake.calls.count { $0 == command } == 4)
        withExtendedLifetime(brew) {}
    }

    @Test func anUnreadableAnswerKeepsBrewsReason() async throws {
        let brew = try SourcesBrew()
        try brew.fail("taps", "Warning: old\nError: boom\nmore")
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        #expect(module.taps.unreadableReason == "boom")
        #expect(module.taps.sources == nil)
        // Not a wrong answer: a second try would only wait twice.
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 1)
        // `content` says it, not the banner.
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func settingsThatCannotBeReadAreNone() async throws {
        let brew = try SourcesBrew()
        try brew.fail("config", "Error: no config")
        let module = makeModule(brew.fake)

        module.readSources()
        await module.waitUntilIdle()

        #expect(module.taps.sources?.settings == BrewEnvSettings.none)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Reads that overlap

    /// Two reads, the first still waiting for brew when the second starts.
    private func overlappingReads(_ brew: SourcesBrew) async throws -> HomebrewModule {
        try brew.answer("taps.1", SourcesBrew.tap("old/one"))
        try brew.answer("taps.2", SourcesBrew.tap("new/one"))
        try brew.hold(1)
        try brew.hold(2)
        let module = makeModule(brew.fake)
        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(1) })
        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(2) })
        return module
    }

    @Test func anOlderReadDoesNotWinOverANewerOne() async throws {
        let brew = try SourcesBrew()
        let module = try await overlappingReads(brew)

        try brew.release(2)
        try #require(try await waitUntil { module.taps.sources?.taps.map(\.name) == ["new/one"] })
        #expect(module.taps.isReading)
        try brew.release(1)
        await module.waitUntilIdle()

        #expect(module.taps.sources?.taps.map(\.name) == ["new/one"])
        #expect(!module.taps.isReading)
        withExtendedLifetime(brew) {}
    }

    /// The check that follows a command relies on it: the answer of its own read shows, even if another
    /// read started meanwhile.
    @Test func anOlderReadShowsUntilTheNewerOneEnds() async throws {
        let brew = try SourcesBrew()
        let module = try await overlappingReads(brew)

        try brew.release(1)
        let shown = try await waitUntil { module.taps.sources?.taps.map(\.name) == ["old/one"] }
        #expect(shown)
        try brew.release(2)
        await module.waitUntilIdle()

        #expect(module.taps.sources?.taps.map(\.name) == ["new/one"])
        withExtendedLifetime(brew) {}
    }

    @Test func aModuleTurnedOffWritesNothing() async throws {
        let brew = try SourcesBrew()
        try brew.hold(1)
        let module = makeModule(brew.fake)
        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(1) })

        module.stop()
        try brew.release(1)
        await module.waitUntilIdle()

        #expect(module.taps.sources == nil)
        #expect(module.taps.unreadableReason == nil)
        withExtendedLifetime(brew) {}
    }
}

extension TapsStore {
    /// brew's reason when the last read failed.
    fileprivate var unreadableReason: String? {
        if case .unreadable(let reason) = content { reason } else { nil }
    }
}
