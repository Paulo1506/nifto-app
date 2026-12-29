// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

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

    @Test func aBrewThatNeverAnswersIsSaid() async throws {
        let brew = try FakeBrew("exec sleep 20")
        let taps = TapsStore(client: BrewClient(executable: brew.url, readTimeLimit: .milliseconds(300)))

        await taps.read()

        #expect(taps.unreadableReason == "Homebrew did not answer in time.")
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

    // MARK: Packages, after a change in Terminal

    private func moduleShowingSources(_ brew: SourcesBrew) async -> HomebrewModule {
        let module = makeModule(brew.fake)
        module.readSources()
        await module.waitUntilIdle()
        return module
    }

    private func packageReads(_ brew: SourcesBrew) -> Int {
        brew.fake.calls.count { $0 == "info --json=v2 --installed" }
    }

    @Test func anotherTrustReadsThePackagesAgain() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answer("trust", SourcesBrew.trust())

        module.readSources()
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 1)
    }

    @Test func anotherSourceReadsThePackagesAgain() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answer("taps", SourcesBrew.tap("acme/x"))

        module.readSources()
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 1)
    }

    /// The first read leaves them too: the module reads the packages by itself when it starts.
    @Test func theSameSourcesLeaveThePackages() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        #expect(packageReads(brew) == 0)

        module.readSources()
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 0)
    }

    /// What changed is not known, until a read works.
    @Test func sourcesReadAfterAFailureReadThePackagesAgain() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answer("taps", "not JSON")
        module.readSources()
        await module.waitUntilIdle()
        #expect(packageReads(brew) == 0)

        try brew.answer("taps", SourcesBrew.tap("getsentry/tools"))
        module.readSources()
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 1)
    }

    /// Two returns to the window close together: the second read shows the change, the first ends later.
    @Test func aChangeSeenByTwoReadsReadsThePackagesOnce() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answer("taps", SourcesBrew.tap("acme/x"))
        try brew.hold(2)

        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(2) })
        module.readSources()
        try #require(try await waitUntil { packageReads(brew) == 1 })
        try brew.release(2)
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 1)
    }

    /// The first two reads overlap, and a source changes between them: the packages read at the start are out of date.
    @Test func aChangeDuringTheFirstReadReadsThePackagesAgain() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)
        try brew.answer("taps.1", SourcesBrew.tap("getsentry/tools"))
        try brew.answer("taps", SourcesBrew.tap("acme/x"))
        try brew.hold(1)
        try brew.hold(2)

        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(1) })
        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(2) })
        try brew.release(1)
        try #require(try await waitUntil { module.taps.sources != nil })
        try brew.release(2)
        await module.waitUntilIdle()

        #expect(packageReads(brew) == 1)
    }
}

extension TapsStore {
    fileprivate var unreadableReason: String? {
        if case .unreadable(let reason) = content { reason } else { nil }
    }
}
