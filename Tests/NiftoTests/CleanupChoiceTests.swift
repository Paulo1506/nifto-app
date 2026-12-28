// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@testable import Nifto

@Suite("Clean up choice")
struct CleanupChoiceTests {
    private static let old = BrewCleanupItem(path: "/opt/homebrew/Cellar/node/24.9.0", size: "96MB")
    private static let download = BrewCleanupItem(path: "/Library/Caches/Homebrew/wget--1.24.tar.gz", size: "2MB")
    private static let empty = BrewCleanupPreview(items: [], freedSpace: nil)

    private static func preview(_ items: [BrewCleanupItem], freed: String? = "98MB") -> BrewCleanupPreview {
        BrewCleanupPreview(items: items, freedSpace: freed)
    }

    @Test func onlyDownloadsLeftNeedTheBox() {
        let full = Self.preview([Self.download], freed: "852.7MB")
        let unticked = CleanupChoice(standard: Self.empty, full: full, unused: [], services: .read([]), pruneAll: false)
        let ticked = CleanupChoice(standard: Self.empty, full: full, unused: [], services: .read([]), pruneAll: true)

        #expect(!unticked.canCleanUp)
        #expect(unticked.parts.isEmpty)
        #expect(unticked.summary == .downloads("852.7MB"))
        #expect(ticked.canCleanUp)
        #expect(ticked.preview == full)
        #expect(ticked.parts == [.allDownloads])
    }

    /// brew prints no total when the files add up to zero bytes: still something to delete.
    @Test func downloadsWithoutATotal() {
        let full = Self.preview([Self.download], freed: nil)
        let choice = CleanupChoice(standard: Self.empty, full: full, unused: [], services: .read([]), pruneAll: false)
        #expect(choice.summary == .downloads(nil))
        #expect(!choice.canCleanUp)
    }

    @Test func onlyUnusedDependencies() {
        let choice = CleanupChoice(
            standard: Self.empty, full: Self.empty, unused: ["c-ares"], services: .read([]), pruneAll: false)
        #expect(choice.canCleanUp)
        #expect(choice.parts == [.unusedDependencies])
        #expect(choice.summary == .unusedOnly(1))
    }

    @Test(arguments: [false, true])
    func everything(pruneAll: Bool) {
        let standard = Self.preview([Self.old, Self.download])
        let full = Self.preview([Self.old, Self.download], freed: "900MB")
        let choice = CleanupChoice(
            standard: standard, full: full, unused: ["c-ares"], services: .read([]), pruneAll: pruneAll)
        #expect(choice.canCleanUp)
        #expect(choice.parts == [.oldVersions, pruneAll ? .allDownloads : .cachedFiles, .unusedDependencies])
        #expect(choice.preview.freedSpace == (pruneAll ? "900MB" : "98MB"))
        #expect(choice.summary == .freed("98MB", unused: 1))
    }

    @Test func oldVersionsOnly() {
        let standard = Self.preview([Self.old])
        let choice = CleanupChoice(standard: standard, full: standard, unused: [], services: .read([]), pruneAll: true)
        #expect(choice.parts == [.oldVersions])
    }

    @Test func nothingAtAll() {
        let choice = CleanupChoice(
            standard: Self.empty, full: Self.empty, unused: [], services: .read([]), pruneAll: false)
        #expect(!choice.canCleanUp)
        #expect(choice.summary == .nothing)
    }

    // MARK: Services of the unused dependencies

    private static func service(
        _ name: String, _ status: BrewService.Status, loaded: Bool = true, registered: Bool = false
    ) -> BrewService {
        BrewService(name: name, status: status, isLoaded: loaded, isRegistered: registered)
    }

    private static func unused(_ names: [String], _ services: ServicesStore.Content) -> CleanupChoice {
        CleanupChoice(standard: empty, full: empty, unused: names, services: services, pruneAll: false)
    }

    @Test func theServicesLeftBehindAreStopped() {
        let choice = Self.unused(
            ["running", "loaded", "registered", "idle", "root"],
            .read([
                Self.service("running", .running(pid: 1), loaded: false),
                Self.service("loaded", .error(exitCode: 1)),
                Self.service("registered", .stopped, loaded: false, registered: true),
                Self.service("idle", .stopped, loaded: false),
                Self.service("root", .administrator, registered: true),
                Self.service("colima", .running(pid: 2)),
            ]))
        #expect(choice.servicesToStop.map(\.name) == ["running", "loaded", "registered"])
        #expect(choice.administratorServices.map(\.name) == ["root"])
        #expect(choice.serviceLeftBehind(by: "idle") == nil)
        #expect(choice.affectsServices)
    }

    /// brew prints a tap formula by its full name; its service and its Cellar folder go by the
    /// short name, which the lines show.
    @Test func aTapFormulaIsMatchedByItsShortName() {
        let choice = Self.unused(["user/tap/pgx"], .read([Self.service("pgx", .running(pid: 1))]))
        #expect(choice.unusedNames == ["pgx"])
        #expect(choice.servicesToStop.map(\.name) == ["pgx"])
    }

    @Test func theReassuranceNeedsServicesKnownAndUntouched() {
        let none = Self.unused(["lima"], .read([]))
        let running = Self.unused(["lima"], .read([Self.service("lima", .running(pid: 1))]))
        let root = Self.unused(["lima"], .read([Self.service("lima", .administrator)]))
        let unreadable = Self.unused(["lima"], .unreadable)
        #expect(none.touchesNothingInUse)
        #expect(!running.touchesNothingInUse)
        #expect(!root.touchesNothingInUse)
        #expect(!unreadable.touchesNothingInUse)
        #expect(unreadable.servicesUnknown)
        #expect(!none.affectsServices)
        #expect(!Self.unused([], .unreadable).servicesUnknown)
    }

    @Test func cleanUpRunsTheCleanupThenRemovesWhatItListed() throws {
        let some = CleanupChoice(
            standard: Self.empty, full: nil, unused: ["lima", "user/tap/x"], services: .read([]), pruneAll: true)
        let none = CleanupChoice(standard: Self.empty, full: nil, unused: [], services: .read([]), pruneAll: false)
        #expect(
            try some.writes().map(\.arguments) == [
                ["cleanup", "--prune=all"], ["uninstall", "--formula", "lima", "x"],
            ])
        #expect(try none.writes().map(\.arguments) == [["cleanup"]])
    }
}
