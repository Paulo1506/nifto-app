// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// What the module reloads after a command: what the command declared it
/// changes, once, even when it failed or was stopped, never when it did not run.
@MainActor
@Suite("HomebrewModule reloads", .serialized, .timeLimit(.minutes(1)))
struct HomebrewReloadTests {

    private static func brewScript(_ extra: String = "") -> String {
        HomebrewModuleTests.brewScript(extra)
    }

    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    /// A command that fails half way (e.g. "Upgrade All" stopped by one package) has still
    /// changed packages: the lists are read again, and the error stays on screen.
    @Test func aFailedPackageCommandStillReloadsTheLists() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) echo 'Error: wget: download failed' >&2; exit 1 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        await module.waitUntilIdle()

        let command = try #require(brew.calls.firstIndex(of: "upgrade --formula wget"))
        #expect(brew.calls[command...].contains("info --json=v2 --installed"))
        #expect(module.session.errorMessage != nil)
        withExtendedLifetime(brew) {}
    }

    /// Stopping the command (the session's cancel, not the module's `stop()`) is the user's
    /// choice: no error, and the lists show what the command had time to change.
    @Test func stoppingTheCommandReloadsWithoutAnError() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)
        let start = ContinuousClock.now

        module.upgrade([wget])
        // Wait until brew itself runs (it logs its call), so the stop interrupts a real process.
        for _ in 0..<500 where !brew.calls.contains("upgrade --formula wget") {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(module.session.runningCommand != nil)
        module.session.cancel()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(module.session.errorMessage == nil)
        let command = try #require(brew.calls.firstIndex(of: "upgrade --formula wget"))
        #expect(brew.calls[command...].contains("info --json=v2 --installed"))
        #expect(module.installed.map(\.name) == ["wget"])
        withExtendedLifetime(brew) {}
    }

    /// A command refused because another one runs changed nothing: no reload for it.
    @Test func aRefusedCommandReloadsNothing() async throws {
        let brew = try FakeBrew(Self.brewScript("upgrade) sleep 1 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        for _ in 0..<10_000 where module.session.runningCommand == nil { await Task.yield() }
        module.install(BrewPackageRef(name: "jq", kind: .formula))
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("install --formula jq"))
        // One reload, for the upgrade.
        #expect(brew.calls.filter { $0 == "info --json=v2 --installed" }.count == 1)
        withExtendedLifetime(brew) {}
    }

    /// An upgrade leaves the old version for cleanup to free: the analysis is refreshed once it
    /// has been loaded, and not run before (it calls brew twice).
    @Test(arguments: [true, false])
    func anUpgradeRefreshesTheCleanupAnalysisOnceLoaded(_ shown: Bool) async throws {
        let brew = try FakeBrew(Self.brewScript())
        let module = makeModule(brew)
        if shown {
            module.previewCleanup()
            await module.waitUntilIdle()
        }
        let start = brew.calls.count

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(brew.calls[start...].contains("cleanup --dry-run") == shown)
        withExtendedLifetime(brew) {}
    }

    /// Turning the module off during a command leaves the state as it was: no reload starts
    /// (it would only be cancelled), and `brew update` does not clear the version shown.
    @Test func turningTheModuleOffReloadsNothing() async throws {
        let brew = try FakeBrew(Self.brewScript("update) sleep 30 ;;"))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        try #require(module.brewVersion == "4.6.0")

        module.updateHomebrew()
        for _ in 0..<500 where !brew.calls.contains("update") { try await Task.sleep(for: .milliseconds(10)) }
        try #require(module.session.isRunning)
        module.stop()
        await module.waitUntilIdle()

        #expect(module.brewVersion == "4.6.0")
        #expect(!module.isReloading)
        withExtendedLifetime(brew) {}
    }
}
