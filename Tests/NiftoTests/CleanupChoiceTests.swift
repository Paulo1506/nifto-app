// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@testable import Nifto

/// What the clean up confirmation and the Maintenance summary say and allow, for each mix of
/// old versions, downloaded files and unused dependencies, with the box ticked or not.
@Suite("Clean up choice")
struct CleanupChoiceTests {
    private static let old = BrewCleanupItem(path: "/opt/homebrew/Cellar/node/24.9.0", size: "96MB")
    private static let download = BrewCleanupItem(path: "/Library/Caches/Homebrew/wget--1.24.tar.gz", size: "2MB")
    private static let empty = BrewCleanupPreview(items: [], freedSpace: nil)

    private static func preview(_ items: [BrewCleanupItem], freed: String? = "98MB") -> BrewCleanupPreview {
        BrewCleanupPreview(items: items, freedSpace: freed)
    }

    /// The Mac this was found on: nothing old, a full cache.
    @Test func onlyDownloadsLeftNeedTheBox() {
        let full = Self.preview([Self.download], freed: "852.7MB")
        let unticked = CleanupChoice(standard: Self.empty, full: full, unused: [], pruneAll: false)
        let ticked = CleanupChoice(standard: Self.empty, full: full, unused: [], pruneAll: true)

        #expect(!unticked.canCleanUp)
        #expect(unticked.parts.isEmpty)
        #expect(unticked.summary == .downloads("852.7MB"))
        #expect(ticked.canCleanUp)
        #expect(ticked.preview == full)
        // Only files: no sentence about old versions.
        #expect(ticked.parts == [.allDownloads])
    }

    /// brew prints no total when the files add up to zero bytes: still something to delete.
    @Test func downloadsWithoutATotal() {
        let full = Self.preview([Self.download], freed: nil)
        let choice = CleanupChoice(standard: Self.empty, full: full, unused: [], pruneAll: false)
        #expect(choice.summary == .downloads(nil))
        #expect(!choice.canCleanUp)
    }

    /// Only unused dependencies: the message names them alone.
    @Test func onlyUnusedDependencies() {
        let choice = CleanupChoice(standard: Self.empty, full: Self.empty, unused: ["c-ares"], pruneAll: false)
        #expect(choice.canCleanUp)
        #expect(choice.parts == [.unusedDependencies])
        #expect(choice.summary == .unusedOnly(1))
    }

    /// Everything: each part says what goes, the box choosing old downloads or all of them.
    @Test(arguments: [false, true])
    func everything(pruneAll: Bool) {
        let standard = Self.preview([Self.old, Self.download])
        let full = Self.preview([Self.old, Self.download], freed: "900MB")
        let choice = CleanupChoice(standard: standard, full: full, unused: ["c-ares"], pruneAll: pruneAll)
        #expect(choice.canCleanUp)
        #expect(choice.parts == [.oldVersions, pruneAll ? .allDownloads : .cachedFiles, .unusedDependencies])
        #expect(choice.preview.freedSpace == (pruneAll ? "900MB" : "98MB"))
        #expect(choice.summary == .freed("98MB", unused: 1))
    }

    /// Old versions only, the cache empty either way.
    @Test func oldVersionsOnly() {
        let standard = Self.preview([Self.old])
        let choice = CleanupChoice(standard: standard, full: standard, unused: [], pruneAll: true)
        #expect(choice.parts == [.oldVersions])
    }

    @Test func nothingAtAll() {
        let choice = CleanupChoice(standard: Self.empty, full: Self.empty, unused: [], pruneAll: false)
        #expect(!choice.canCleanUp)
        #expect(choice.summary == .nothing)
    }
}
