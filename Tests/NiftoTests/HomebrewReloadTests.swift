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

    private static let catalogueDate = Date(timeIntervalSince1970: 1_800_000_000)

    /// A cache folder for a fake brew, with this file of `api/internal` dated `catalogueDate`.
    private func makeCache(with file: String) throws -> URL {
        let cache = FileManager.default.temporaryDirectory.appending(path: "nifto-cache-\(UUID().uuidString)")
        let folder = cache.appending(path: "api/internal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: file).path
        try Data().write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.modificationDate: Self.catalogueDate], ofItemAtPath: path)
        return cache
    }

    /// The Homebrew line dates the catalogue in the cache folder brew names.
    @Test func aReloadReadsTheDateOfTheCatalogue() async throws {
        let cache = try makeCache(with: "packages.arm64_tahoe.jws.json")
        defer { try? FileManager.default.removeItem(at: cache) }
        let brew = try FakeBrew(BrewScript.wgetOutdated("--cache) echo '\(cache.path)' ;;"))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.lastUpdate == Self.catalogueDate)
        withExtendedLifetime(brew) {}
    }

    /// Without its catalogue and offline, brew reads no package: the line still says when the last update was.
    @Test func aFailedReloadStillReadsTheDate() async throws {
        let cache = try makeCache(with: "packages.arm64_tahoe.jws.json.payload")
        defer { try? FileManager.default.removeItem(at: cache) }
        let brew = try FakeBrew(
            """
            case "$1" in
            --version) echo 'Homebrew 4.6.0' ;;
            --cache) echo '\(cache.path)' ;;
            *) echo 'Error: Failed to download the catalogue' >&2; exit 1 ;;
            esac
            """)
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.isEmpty)
        #expect(module.lastUpdate == Self.catalogueDate)
        withExtendedLifetime(brew) {}
    }

    /// Cancelled, brew no longer names its cache folder: the date stays, instead of becoming "Never updated".
    @Test func aCancelledReloadKeepsTheDate() async throws {
        let cache = try makeCache(with: "packages.arm64_tahoe.jws.json")
        let gate = cache.appending(path: "gate")
        defer { try? FileManager.default.removeItem(at: cache) }
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                "--cache) echo '\(cache.path)' ;;",
                before: "if [ \"$1\" = info ] && [ -f '\(gate.path)' ]; then exec sleep 30; fi"))
        let module = await loadedModule(brew)
        #expect(module.lastUpdate == Self.catalogueDate)

        // The second reload waits for the packages; turning the module off cancels it.
        try Data().write(to: gate)
        module.reload()
        try #require(try await waitUntil { brew.calls.count { $0 == "info --json=v2 --installed" } == 2 })
        module.stop()
        await module.waitUntilIdle()

        #expect(module.lastUpdate == Self.catalogueDate)
        withExtendedLifetime(brew) {}
    }

    /// A command that fails half way (e.g. "Upgrade All" stopped by one package) has still
    /// changed packages: the lists are read again, and the error stays on screen.
    @Test func aFailedPackageCommandStillReloadsTheLists() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) echo 'Error: wget: download failed' >&2; exit 1 ;;"))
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
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)
        let start = ContinuousClock.now

        module.upgrade([wget])
        // Wait until brew itself runs (it logs its call), so the stop interrupts a real process.
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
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
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 1 ;;"))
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
        let brew = try FakeBrew(BrewScript.wgetOutdated())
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
        let brew = try FakeBrew(BrewScript.wgetOutdated("update) sleep 30 ;;"))
        let module = await loadedModule(brew)
        try #require(module.brewVersion == "4.6.0")

        module.updateHomebrew()
        for _ in 0..<500 where !brew.calls.contains("update") { try await Task.sleep(for: .milliseconds(10)) }
        try #require(module.session.isRunning)
        module.stop()
        await module.waitUntilIdle()

        #expect(module.brewVersion == "4.6.0")
        // Nothing was read again after the update: brew's last call is still the update.
        #expect(brew.calls.last == "update")
        withExtendedLifetime(brew) {}
    }
}
