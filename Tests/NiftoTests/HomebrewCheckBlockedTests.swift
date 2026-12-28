// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

extension HomebrewCheckTests {

    private static let blocked = "HOMEBREW_NO_AUTO_UPDATE: set"

    private var config: URL { cache.appending(path: "config") }

    private func setConfig(_ text: String) throws {
        try text.write(to: config, atomically: true, encoding: .utf8)
    }

    /// `brew config` prints the file, and fails without it.
    private func makeConfiguredBrew(before: String = "") throws -> FakeBrew {
        try makeBrew(update: good(), others: "config) cat '\(config.path)' ;;", before: before)
    }

    private func configCalls(_ brew: FakeBrew) -> Int { brew.calls.count { $0 == "config" } }

    @Test func aReloadSeesThatBrewSettingsBlockTheCheck() async throws {
        try setConfig(Self.blocked)
        let brew = try makeConfiguredBrew()
        turnOn()
        let module = makeCheckedModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.isCheckBlockedByBrew)
        #expect(module.checkDecision == .off)
        #expect(!module.taps.wasRead)
        withExtendedLifetime(brew) {}
    }

    /// Were the block not kept, the check would start again at once, for ever.
    @Test func aVariableAddedMeanwhileStopsTheNextCheck() async throws {
        try setConfig("")
        let brew = try makeConfiguredBrew()
        let module = try await startedModule(brew)
        try setConfig(Self.blocked)

        turnOn()
        try #require(try await waitUntil { configCalls(brew) >= 2 })
        await module.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(300))

        #expect(module.checkDecision == .off)
        #expect(configCalls(brew) == 2)
        #expect(!brew.calls.contains("update"))
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theCheckComesBackOnceTheVariableIsGone() async throws {
        try setConfig(Self.blocked)
        let brew = try makeConfiguredBrew()
        turnOn()
        let module = makeCheckedModule(brew)
        module.readBrewSettings()
        await module.waitUntilIdle()
        try #require(module.isCheckBlockedByBrew)

        try setConfig("")
        module.readBrewSettings()
        await module.waitUntilIdle()

        #expect(!module.isCheckBlockedByBrew)
        #expect(record.isEnabled)
        #expect(module.checkDecision == .runNow)
        withExtendedLifetime(brew) {}
    }

    @Test func anOlderReadDoesNotReplaceANewerOne() async throws {
        try setConfig("")
        try Data().write(to: gate)
        let first = cache.appending(path: "first")
        let brew = try makeConfiguredBrew(
            before: """
                if [ "$1" = config ] && [ ! -f '\(first.path)' ]; then
                touch '\(first.path)'; \(waitForGate); exit 0; fi
                """)
        let module = makeCheckedModule(brew)
        module.readBrewSettings()
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: first.path) })

        try setConfig(Self.blocked)
        module.readBrewSettings()
        try #require(try await waitUntil { module.isCheckBlockedByBrew })
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.isCheckBlockedByBrew)
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedReadKeepsTheLastAnswer() async throws {
        try setConfig(Self.blocked)
        let brew = try makeConfiguredBrew()
        let module = makeCheckedModule(brew)
        module.readBrewSettings()
        await module.waitUntilIdle()
        try #require(module.isCheckBlockedByBrew)

        try FileManager.default.removeItem(at: config)
        module.readBrewSettings()
        await module.waitUntilIdle()

        #expect(configCalls(brew) == 2)
        #expect(module.isCheckBlockedByBrew)
        withExtendedLifetime(brew) {}
    }

    @Test func withoutAnyAnswerTheCheckRuns() async throws {
        let brew = try makeConfiguredBrew()
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        #expect(!module.isCheckBlockedByBrew)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
