// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Homebrew unreadable banner", .serialized, .timeLimit(.minutes(1)))
final class UnreadableBannerTests {

    enum Read: String, CaseIterable {
        case packages = "info"
        case updates = "outdated"

        func message(_ reason: String) -> String {
            switch self {
            case .packages: "Nifto could not get this information from Homebrew.\n\(reason)"
            case .updates: "Nifto could not read the list of updates from Homebrew.\n\(reason)"
            }
        }
    }

    private let folder = FileManager.default.temporaryDirectory.appending(path: "nifto-banner-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func reasonFile(_ read: Read) -> URL { folder.appending(path: read.rawValue) }

    private func fail(_ read: Read, _ reason: String) throws {
        try Data("Error: \(reason)".utf8).write(to: reasonFile(read))
    }

    private func repair(_ read: Read) throws { try FileManager.default.removeItem(at: reasonFile(read)) }

    /// `info` and `outdated` fail with the text of their file, as long as it is there.
    private func makeBrew(_ extra: String = "") throws -> FakeBrew {
        try FakeBrew(
            BrewScript.wgetOutdated(
                "doctor) exit 0 ;;\n" + extra,
                before: "if [ -e '\(folder.path)'/\"$1\" ]; then cat '\(folder.path)'/\"$1\" >&2; exit 1; fi"))
    }

    private func reload(_ module: HomebrewModule) async {
        module.reload()
        await module.waitUntilIdle()
    }

    @Test(arguments: Read.allCases)
    func aClosedReasonStaysClosed(_ read: Read) async throws {
        let brew = try makeBrew()
        try fail(read, "a was renamed")
        let module = await loadedModule(brew)
        #expect(module.session.errorMessage == read.message("a was renamed"))

        module.session.dismissError()
        await reload(module)

        #expect(module.session.errorMessage == nil)
        #expect(module.updates.areUnreadable)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: Read.allCases)
    func anotherReasonIsSaid(_ read: Read) async throws {
        let brew = try makeBrew()
        try fail(read, "a was renamed")
        let module = await loadedModule(brew)
        module.session.dismissError()

        try fail(read, "b was renamed")
        await reload(module)
        #expect(module.session.errorMessage == read.message("b was renamed"))

        try fail(read, "a was renamed")
        await reload(module)
        #expect(module.session.errorMessage == read.message("a was renamed"))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: Read.allCases)
    func aReasonThatComesBackAfterAGoodReadIsSaid(_ read: Read) async throws {
        let brew = try makeBrew()
        try fail(read, "a was renamed")
        let module = await loadedModule(brew)
        module.session.dismissError()

        try repair(read)
        await reload(module)
        #expect(module.session.errorMessage == nil)
        try fail(read, "a was renamed")
        await reload(module)

        #expect(module.session.errorMessage == read.message("a was renamed"))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: Read.allCases)
    func aBannerClearedByACommandComesBack(_ read: Read) async throws {
        let brew = try makeBrew()
        try fail(read, "a was renamed")
        let module = await loadedModule(brew)

        module.doctor()
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == nil)
        await reload(module)

        #expect(module.session.errorMessage == read.message("a was renamed"))
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: Read.allCases)
    func aGoodReadClosesItsBanner(_ read: Read) async throws {
        let brew = try makeBrew()
        try fail(read, "a was renamed")
        let module = await loadedModule(brew)
        try #require(module.session.errorMessage != nil)

        try repair(read)
        await reload(module)

        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func thePackagesReplaceTheBannerOfTheUpdates() async throws {
        let brew = try makeBrew()
        try fail(.updates, "a was renamed")
        let module = await loadedModule(brew)

        try fail(.packages, "boom")
        await reload(module)

        #expect(module.session.errorMessage == Read.packages.message("boom"))
        withExtendedLifetime(brew) {}
    }

    /// The updates are not reached then: they did not work in between.
    @Test func updatesClosedStayClosedWhenThePackagesFailInBetween() async throws {
        let brew = try makeBrew()
        try fail(.updates, "a was renamed")
        let module = await loadedModule(brew)
        module.session.dismissError()

        try fail(.packages, "boom")
        await reload(module)
        #expect(module.session.errorMessage == Read.packages.message("boom"))
        try repair(.packages)
        await reload(module)

        #expect(module.session.errorMessage == nil)
        #expect(module.updates.areUnreadable)
        withExtendedLifetime(brew) {}
    }

    /// The cleanup analysis fails with the very same words.
    @Test func closingTheErrorOfAnotherReadClosesNothingElse() async throws {
        let brew = try makeBrew("cleanup) echo 'Error: boom' >&2; exit 1 ;;")
        let module = await loadedModule(brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        try #require(module.session.errorMessage == Read.packages.message("boom"))
        module.session.dismissError()

        try fail(.packages, "boom")
        await reload(module)

        #expect(module.session.errorMessage == Read.packages.message("boom"))
        withExtendedLifetime(brew) {}
    }
}
