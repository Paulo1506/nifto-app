// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Adding, trusting or no longer trusting a source, and what each command reads again.
@MainActor
@Suite("Homebrew sources, changing", .serialized, .timeLimit(.minutes(1)))
struct HomebrewSourcesTests {

    // MARK: Trusting

    private static let sentry = "getsentry/tools/sentry"

    private func formula(_ name: String) throws -> BrewTrustTarget {
        try #require(BrewTrustTarget(kind: .formula, name: name))
    }

    /// A module whose sources were read once.
    private func moduleShowingSources(_ brew: SourcesBrew) async -> HomebrewModule {
        let module = makeModule(brew.fake)
        module.readSources()
        await module.waitUntilIdle()
        return module
    }

    @Test func trustingRereadsTheList() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answerAfterCommand("trust", SourcesBrew.trust(formulae: [Self.sentry]))
        let before = brew.fake.calls.count

        module.trust(try formula(Self.sentry))
        await module.waitUntilIdle()

        let calls = brew.fake.calls.dropFirst(before)
        #expect(calls.first == "trust --formula getsentry/tools/sentry")
        #expect(calls.count { $0 == "trust --json=v1" } == 1)
        #expect(calls.count { $0.hasPrefix("tap-info") } == 1)
        #expect(calls.contains("info --json=v2 --installed"))
        #expect(module.taps.sources?.trust?.formulae == [Self.sentry])
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func trustRefusedWhileAnotherCommandRuns() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.holdInstall()
        module.install(wget)
        try #require(try await waitUntil { brew.fake.calls.contains("install --formula wget") })
        let before = brew.fake.calls.count

        module.trust(try formula(Self.sentry))
        try #require(try await waitUntil { module.session.errorMessage != nil })

        #expect(module.session.errorMessage == "Another Homebrew command is running. Wait for it to finish.")
        #expect(brew.fake.calls.count == before)
        try brew.releaseInstall()
        await module.waitUntilIdle()
        #expect(!brew.fake.calls.contains("trust --formula getsentry/tools/sentry"))
        withExtendedLifetime(brew) {}
    }

    @Test func trustThatDidNotTakeSaysSo() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)

        module.trust(try formula(Self.sentry))
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == "sentry is not in Homebrew's trust list.")
        withExtendedLifetime(brew) {}
    }

    /// brew's own message stays: nothing to check after a failure.
    @Test func aFailedTrustKeepsBrewsError() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.failCommands()

        module.trust(try formula(Self.sentry))
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == "The command failed (code 1). Details are in the output below.")
        withExtendedLifetime(brew) {}
    }

    @Test func untrustThatDidNotTakeSaysSo() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)

        module.untrust(try formula("getsentry/tools/sentry-cli"))
        await module.waitUntilIdle()

        #expect(brew.fake.calls.contains("untrust --formula getsentry/tools/sentry-cli"))
        #expect(module.session.errorMessage == "sentry-cli is still in Homebrew's trust list.")

        try brew.answerAfterCommand("trust", SourcesBrew.trust())
        module.untrust(try formula("getsentry/tools/sentry-cli"))
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aProofThatCannotBeReadSaysSo() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.fail("taps", "Error: boom")

        module.trust(try formula(Self.sentry))
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == "Nifto could not read the sources from Homebrew.")
        withExtendedLifetime(brew) {}
    }

    @Test func aCommandReadsSourcesNeverRead() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)

        module.trust(try formula(Self.sentry))
        await module.waitUntilIdle()

        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 1)
        #expect(module.session.errorMessage == "sentry is not in Homebrew's trust list.")
        withExtendedLifetime(brew) {}
    }

    /// brew lists such a source, and its packages, under the address instead of the name.
    @Test func aSourceOnAnotherAddressIsProvedByBrewsAnswer() async throws {
        let address = "https://gitlab.com/acme/homebrew-x.git"
        let onGitLab = #""remote": "\#(address)", "custom_remote": true"#
        let source = try #require(BrewTrustTarget(kind: .tap, name: "acme/x"))
        let tool = try #require(BrewTrustTarget(kind: .cask, name: "acme/x/tool"))
        let brew = try SourcesBrew()
        try brew.answer("taps", SourcesBrew.tap("acme/x", trusted: false, onGitLab))
        try brew.answer("trust", SourcesBrew.trust())
        let module = await moduleShowingSources(brew)
        #expect(module.taps.sources?.lists(source) == false)

        try brew.answerAfterCommand("taps", SourcesBrew.tap("acme/x", trusted: true, onGitLab))
        try brew.answerAfterCommand("trust", SourcesBrew.trust(taps: [address]))
        module.trust(source)
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == nil)
        #expect(module.taps.sources?.lists(source) == true)

        try brew.answerAfterCommand("trust", SourcesBrew.trust(casks: ["\(address)/tool"]))
        module.trust(tool)
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == nil)
        #expect(module.taps.sources?.lists(tool) == true)
        #expect(module.taps.sources?.lists(try formula("other/y/tool")) == false)
        withExtendedLifetime(brew) {}
    }

    /// What the button of each question runs.
    @Test func confirmingRunsTrust() async throws {
        let brew = try SourcesBrew()
        try brew.answer(
            "taps",
            SourcesBrew.tap(
                "getsentry/tools", trusted: false,
                #""formula_names": ["getsentry/tools/sentry-cli", "getsentry/tools/sentry-wizard"]"#))
        let module = await moduleShowingSources(brew)
        let sources = try #require(module.taps.sources)
        let packages = try #require(SourceRows.rows(sources, installed: [], hidden: []).first?.children)
        let cli = try #require(packages.first { $0.name == "sentry-cli" })
        let wizard = try #require(packages.first { $0.name == "sentry-wizard" })

        try #require(TrustQuestion.trust(wizard, in: sources)).perform(on: module)
        await module.waitUntilIdle()
        #expect(brew.fake.calls.contains("trust --formula getsentry/tools/sentry-wizard"))

        try #require(TrustQuestion.stopTrusting(cli, in: sources, installed: [])).perform(on: module)
        await module.waitUntilIdle()
        #expect(brew.fake.calls.contains("untrust --formula getsentry/tools/sentry-cli"))
        withExtendedLifetime(brew) {}
    }

    // MARK: Adding

    /// brew exits 0 and prints nothing for a source already there.
    @Test func addingAnAddedSourceIsNotAnError() async throws {
        let brew = try SourcesBrew()
        try brew.answer("taps", SourcesBrew.tap("acme/x"))
        let module = await moduleShowingSources(brew)

        module.addSource("Acme/homebrew-x", remote: nil)
        await module.waitUntilIdle()

        #expect(brew.fake.calls.contains("tap Acme/homebrew-x"))
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func addingASourceRunsTapWithItsAddress() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answerAfterCommand("taps", SourcesBrew.tap("acme/tap"))
        let accepted = try AddSourceCheck.check(
            name: "Acme/homebrew-tap", address: " https://gitlab.com/acme/tap.git ", isAdded: { _ in false }
        ).get()

        module.addSource(accepted.name, remote: accepted.remote)
        await module.waitUntilIdle()

        #expect(brew.fake.calls.contains("tap acme/tap https://gitlab.com/acme/tap.git"))
        #expect(module.taps.sources?.contains(source: "acme/tap") == true)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func anInvalidNameNeverReachesBrew() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)

        module.addSource("-x/y", remote: nil)
        await module.waitUntilIdle()

        #expect(brew.fake.calls.isEmpty)
        #expect(module.session.errorMessage == "This name contains characters Homebrew does not accept.")
        withExtendedLifetime(brew) {}
    }

    @Test func anAddThatDidNotTakeSaysSo() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)

        module.addSource("acme/x", remote: "https://gitlab.com/acme/x.git")
        await module.waitUntilIdle()

        #expect(brew.fake.calls.contains("tap acme/x https://gitlab.com/acme/x.git"))
        #expect(module.session.errorMessage == "Homebrew did not add acme/x.")
        withExtendedLifetime(brew) {}
    }

    // MARK: Until the check is done

    /// The opposite command, run before the check, would make it say that this one did nothing.
    @Test func noOtherCommandUntilTheSourcesAreRead() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.answerAfterCommand("trust", SourcesBrew.trust(formulae: [Self.sentry]))
        try brew.hold(2)

        module.trust(try formula(Self.sentry))
        try #require(try await waitUntil { brew.hasStarted(2) && !module.outdated.isEmpty })
        // The reload of the packages ends meanwhile: only the sources are kept waiting.
        let freed = try await waitUntil(attempts: 100) { !module.isBusy }

        #expect(!freed)
        try brew.release(2)
        await module.waitUntilIdle()
        #expect(!module.isBusy)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// A read no command waits for leaves the buttons usable.
    @Test func readingTheSourcesAloneBlocksNothing() async throws {
        let brew = try SourcesBrew()
        try brew.hold(1)
        let module = makeModule(brew.fake)

        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(1) })

        #expect(module.taps.isReading)
        #expect(!module.isBusy)
        try brew.release(1)
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    /// Stopping is the user's choice: no message, and the sources show what the command had time to do.
    @Test func aStoppedAddSaysNothing() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.holdCommands()

        module.addSource("acme/x", remote: nil)
        try #require(try await waitUntil { brew.fake.calls.contains("tap acme/x") })
        module.session.cancel()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == nil)
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 2)
        withExtendedLifetime(brew) {}
    }

    /// The sources shown are then those from before the command: they prove nothing.
    @Test func aModuleTurnedOffChecksNothing() async throws {
        let brew = try SourcesBrew()
        let module = await moduleShowingSources(brew)
        try brew.hold(2)

        module.trust(try formula(Self.sentry))
        try #require(try await waitUntil { brew.hasStarted(2) })
        module.stop()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == nil)
        #expect(!module.isBusy)
        withExtendedLifetime(brew) {}
    }

    // MARK: What a command reads again

    /// No brew call for a screen nobody opened.
    @Test func sourcesAreReadAgainOnlyOnceShown() async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)

        module.install(wget)
        await module.waitUntilIdle()
        #expect(!brew.fake.calls.contains { $0.hasPrefix("tap-info") })

        module.readSources()
        await module.waitUntilIdle()
        module.install(wget)
        await module.waitUntilIdle()
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 2)

        // The analytics setting changes nothing in the sources.
        module.setAnalytics(true)
        await module.waitUntilIdle()
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 2)
        withExtendedLifetime(brew) {}
    }

    /// A read that started before the end of a command may have missed what it changed.
    @Test func sourcesStillBeingReadAreReadAgain() async throws {
        let brew = try SourcesBrew()
        try brew.hold(1)
        let module = makeModule(brew.fake)
        module.readSources()
        try #require(try await waitUntil { brew.hasStarted(1) })

        module.install(wget)
        let readAgain = try await waitUntil { brew.hasStarted(2) }

        #expect(readAgain)
        try brew.release(1)
        await module.waitUntilIdle()
        withExtendedLifetime(brew) {}
    }

    enum Command: CaseIterable {
        case add, trust, untrust, install
    }

    /// Another source, or another trust, may change what brew finds; an install does not.
    @Test(arguments: Command.allCases)
    func sourceCommandsSearchBrewAgain(_ command: Command) async throws {
        let brew = try SourcesBrew()
        let module = makeModule(brew.fake)
        module.search("foo")
        await module.waitUntilIdle()
        try #require(brew.fake.calls.count { $0 == "search --formula foo" } == 1)

        switch command {
        case .add: module.addSource("acme/x", remote: nil)
        case .trust: module.trust(try formula(Self.sentry))
        case .untrust: module.untrust(try formula(Self.sentry))
        case .install: module.install(wget)
        }
        await module.waitUntilIdle()

        #expect(brew.fake.calls.count { $0 == "search --formula foo" } == (command == .install ? 1 : 2))
        withExtendedLifetime(brew) {}
    }
}
