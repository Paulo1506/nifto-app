// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("HomebrewModule reloads", .serialized, .timeLimit(.minutes(1)))
struct HomebrewReloadTests {

    private static let catalogueDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeCache(with file: String) throws -> URL {
        let cache = FileManager.default.temporaryDirectory.appending(path: "nifto-cache-\(UUID().uuidString)")
        let folder = cache.appending(path: "api/internal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: file).path
        try Data().write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.modificationDate: Self.catalogueDate], ofItemAtPath: path)
        return cache
    }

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

    @Test func stoppingTheCommandReloadsWithoutAnError() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) sleep 30 ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        // Wait until brew itself runs (it logs its call), so the stop interrupts a real process.
        try #require(try await waitUntil { brew.calls.contains("upgrade --formula wget") })
        let start = ContinuousClock.now
        module.session.cancel()
        await module.waitUntilIdle()

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(module.session.errorMessage == nil)
        let command = try #require(brew.calls.firstIndex(of: "upgrade --formula wget"))
        #expect(brew.calls[command...].contains("info --json=v2 --installed"))
        #expect(module.installed.map(\.name) == ["wget"])
        withExtendedLifetime(brew) {}
    }

    @Test func aRefusedCommandReloadsNothing() async throws {
        let gate = try makeGate()
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(BrewScript.wgetOutdated("upgrade) \(BrewScript.wait(for: gate)) ;;"))
        let module = makeModule(brew)

        module.upgrade([wget])
        try #require(try await waitUntil { module.session.isRunning })
        module.install(BrewPackageRef(name: "jq", kind: .formula))
        try #require(try await waitUntil { module.session.errorMessage != nil })
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("install --formula jq"))
        // One reload, for the upgrade.
        #expect(brew.calls.filter { $0 == "info --json=v2 --installed" }.count == 1)
        withExtendedLifetime(brew) {}
    }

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

    @Test func turningTheModuleOffReloadsNothing() async throws {
        let brew = try FakeBrew(BrewScript.wgetOutdated("update) sleep 30 ;;"))
        let module = await loadedModule(brew)
        try #require(module.brewVersion == "4.6.0")

        module.updateHomebrew()
        try #require(try await waitUntil { brew.calls.contains("update") })
        try #require(module.session.isRunning)
        module.stop()
        await module.waitUntilIdle()

        #expect(module.brewVersion == "4.6.0")
        #expect(brew.calls.last == "update")
        withExtendedLifetime(brew) {}
    }
}
