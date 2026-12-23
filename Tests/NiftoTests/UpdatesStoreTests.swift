// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The list of updates, read with the packages, and what shows when brew cannot give it.
@MainActor
@Suite("Homebrew updates", .serialized, .timeLimit(.minutes(1)))
struct UpdatesStoreTests {

    /// `brew outdated` stops at the first renamed formula to migrate (Homebrew 7.0.22): the rest still shows, with
    /// brew's reason in the banner, not a pointer to an output that holds no read.
    @Test func unreadableUpdatesLeaveTheRestUpToDate() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                #"list) if [ "$2" = --formula ]; then printf 'wget\nfoo\n'; fi ;;"#,
                before: #"""
                    if [ "$1" = outdated ]; then
                      printf 'Error: a was renamed to b and needs to be migrated by running:\n  brew migrate a\n' >&2
                      exit 1
                    fi
                    if [ "$1 $3 $4" = "info --formula foo" ]; then echo 'Error: Refusing to load foo.' >&2; exit 1; fi
                    """#))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.hidden.map(\.ref.name) == ["foo"])
        #expect(module.updates.areUnreadable)
        #expect(
            module.session.errorMessage == """
                Nifto could not read the list of updates from Homebrew.
                a was renamed to b and needs to be migrated by running:
                  brew migrate a
                """)
        withExtendedLifetime(brew) {}
    }

    /// The list from before may name packages upgraded since.
    @Test func unreadableUpdatesKeepTheErrorOfTheCommandAndNoOldList() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "nifto-fails-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                "upgrade) touch '\(marker.path)'; exit 1 ;;",
                before: "if [ \"$1\" = outdated ] && [ -e '\(marker.path)' ]; then exit 1; fi"))
        let module = await loadedModule(brew)
        try #require(module.outdated.map(\.name) == ["wget"])

        module.upgrade([wget])
        await module.waitUntilIdle()

        #expect(module.updates.areUnreadable)
        #expect(module.outdated.isEmpty)
        #expect(module.session.errorMessage == "The command failed (code 1). Details are in the output below.")
        withExtendedLifetime(brew) {}
    }

    @Test func updatesReadAgainAreNoLongerUnreadable() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "nifto-fails-\(UUID().uuidString)")
        try Data().write(to: marker)
        defer { try? FileManager.default.removeItem(at: marker) }
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(before: "if [ \"$1\" = outdated ] && [ -e '\(marker.path)' ]; then exit 1; fi"))
        let module = await loadedModule(brew)
        try #require(module.updates.areUnreadable)
        #expect(module.session.errorMessage == "Nifto could not read the list of updates from Homebrew.")
        try FileManager.default.removeItem(at: marker)

        module.reload()
        await module.waitUntilIdle()

        #expect(!module.updates.areUnreadable)
        #expect(module.outdated.map(\.name) == ["wget"])
        withExtendedLifetime(brew) {}
    }

    /// The other reads do not point to the output either.
    @Test func aFailedReadGivesBrewsReason() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(before: "if [ \"$1\" = info ]; then echo 'Error: boom' >&2; exit 1; fi"))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == "Nifto could not get this information from Homebrew.\nboom")
        withExtendedLifetime(brew) {}
    }

    /// The message follows the last read: another reason replaces it, a read that works removes it.
    @Test func theMessageFollowsTheLastRead() async throws {
        let reason = FileManager.default.temporaryDirectory.appending(path: "nifto-reason-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: reason) }
        try Data("Error: a was renamed".utf8).write(to: reason)
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                before: "if [ \"$1\" = outdated ] && [ -e '\(reason.path)' ]; then cat '\(reason.path)' >&2; exit 1; fi"
            ))
        let module = await loadedModule(brew)
        let message = "Nifto could not read the list of updates from Homebrew."
        try #require(module.session.errorMessage == message + "\na was renamed")

        try Data("Error: c was renamed".utf8).write(to: reason)
        module.reload()
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == message + "\nc was renamed")

        try FileManager.default.removeItem(at: reason)
        module.reload()
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// The updates were not reached: an empty list would say that everything is up to date.
    @Test(arguments: ["info", "--version"])
    func anEarlierFailedReadLeavesTheUpdatesUnreadable(_ command: String) async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(before: "if [ \"$1\" = \(command) ]; then echo 'Error: boom' >&2; exit 1; fi"))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.updates.areUnreadable)
        #expect(module.session.errorMessage == "Nifto could not get this information from Homebrew.\nboom")
        withExtendedLifetime(brew) {}
    }

    /// Turning the module off during the read is not a failure: the list stays.
    @Test func stoppingTheReadKeepsTheList() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "nifto-hold-\(UUID().uuidString)")
        let started = marker.appendingPathExtension("started")
        defer { for file in [marker, started] { try? FileManager.default.removeItem(at: file) } }
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                before: """
                    if [ "$1" = outdated ] && [ -e '\(marker.path)' ]; then touch '\(started.path)'; exec sleep 30; fi
                    """))
        let module = await loadedModule(brew)
        try #require(module.outdated.map(\.name) == ["wget"])
        try Data().write(to: marker)

        module.reload()
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: started.path) })
        module.stop()
        await module.waitUntilIdle()

        #expect(module.outdated.map(\.name) == ["wget"])
        #expect(!module.updates.areUnreadable)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }
}
