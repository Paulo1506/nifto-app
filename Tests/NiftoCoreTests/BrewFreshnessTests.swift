// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("BrewFreshness")
final class BrewFreshnessTests {

    private static let catalogue = "cache/api/internal/packages.arm64_tahoe.jws.json"
    private static let older = Date(timeIntervalSince1970: 1_800_000_000)
    private static let newer = older.addingTimeInterval(86_400)

    private let folder = FileManager.default.temporaryDirectory.appending(path: "brew-dates-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func write(_ path: String, _ date: Date) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    private func lastUpdate(cache: String? = "cache") -> Date? {
        let client = BrewClient(executable: folder.appending(path: "prefix/bin/brew"))
        return BrewFreshness.lastSuccessfulUpdate(
            cacheFolder: cache.map { folder.appending(path: $0) }, repositories: client.repositories)
    }

    @Test(arguments: [(older, newer), (newer, older)])
    func theApiCacheDatesTheLastGoodUpdate(_ downloaded: Date, _ fetched: Date) throws {
        try write(Self.catalogue, downloaded)
        try write("prefix/.git/FETCH_HEAD", fetched)

        #expect(lastUpdate() == downloaded)
    }

    @Test func nestedCatalogueFilesAreFound() throws {
        try write(Self.catalogue, Self.older)
        try write("cache/downloads/x.jws.json", Self.newer)

        #expect(lastUpdate() == Self.older)
    }

    /// A former macOS version's catalogue may still be there.
    @Test func theNewestCatalogueCounts() throws {
        try write(Self.catalogue, Self.newer)
        try write("cache/api/internal/packages.arm64_sequoia.jws.json", Self.older)
        try write("cache/api/formula.jws.json", Self.older)

        #expect(lastUpdate() == Self.newer)
    }

    @Test func aReadDoesNotCountAsAnUpdate() throws {
        try write(Self.catalogue, Self.older)
        try write(Self.catalogue + ".payload", Self.newer)

        #expect(lastUpdate() == Self.older)
    }

    /// An update that receives something else than the catalogue deletes it, and leaves its payload.
    @Test func aDeletedCatalogueKeepsItsPayloadDate() throws {
        try write(Self.catalogue + ".payload", Self.older)
        try write("prefix/.git/FETCH_HEAD", Self.newer)

        #expect(lastUpdate() == Self.older)
    }

    /// The repository is the prefix on Apple Silicon, `<prefix>/Homebrew` on Intel.
    @Test(arguments: [".git", "Homebrew/.git"], ["cache", nil])
    func withoutTheApiFetchHeadIsUsed(_ gitFolder: String, _ cache: String?) throws {
        try write("prefix/\(gitFolder)/FETCH_HEAD", Self.older)

        #expect(lastUpdate(cache: cache) == Self.older)
    }

    /// The catalogue stays from when the API was used, and no update moves its date any more.
    @Test func withoutTheAPIGitDatesTheUpdate() async throws {
        try write(Self.catalogue, Self.older)
        try write("prefix/.git/FETCH_HEAD", Self.newer)
        let bin = folder.appending(path: "prefix/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let brew = try FakeBrew(
            """
            case "$1" in
            config) echo 'HOMEBREW_NO_INSTALL_FROM_API: set' ;;
            --cache) echo '\(folder.appending(path: "cache").path)' ;;
            esac
            """)
        // Where the client is says where the repository is.
        let link = bin.appending(path: "brew")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: brew.url)
        let client = BrewClient(executable: link)

        let settings = try await client.envSettings()

        #expect(await client.lastSuccessfulUpdate(settings: settings) == Self.newer)
        #expect(await client.lastSuccessfulUpdate(settings: BrewEnvSettings.none) == Self.older)
        #expect(await client.lastSuccessfulUpdate(settings: nil) == Self.older)
        withExtendedLifetime(brew) {}
    }

    @Test func onlyANewerDateProvesTheUpdate() {
        let now = Self.newer
        #expect(BrewFreshness.hasMoved(from: Self.older, to: Self.older + 1, now: now))
        #expect(BrewFreshness.hasMoved(from: nil, to: Self.older, now: now))
        #expect(!BrewFreshness.hasMoved(from: Self.older, to: Self.older, now: now))
        #expect(!BrewFreshness.hasMoved(from: Self.older, to: nil, now: now))
    }

    @Test func theProofIgnoresADateInTheFuture() {
        let now = Self.older
        #expect(BrewFreshness.hasMoved(from: now + 86_400, to: now - 1, now: now))
        #expect(!BrewFreshness.hasMoved(from: now - 1, to: now + 86_400, now: now))
    }

    @Test func nothingMeansNeverUpdated() {
        #expect(lastUpdate() == nil)
    }

    @Test(arguments: [("echo /tmp/c", "/tmp/c"), ("echo oops", nil), ("echo /tmp/c; exit 1", nil)])
    func theCacheFolderComesFromBrew(_ script: String, _ path: String?) async throws {
        let brew = try FakeBrew(script)
        let folder = await BrewClient(executable: brew.url).cacheFolder()

        #expect(folder?.path == path)
        #expect(brew.calls == ["--cache"])
        withExtendedLifetime(brew) {}
    }

    /// `brew update` moves git's date even when it fails: it must not pass for the catalogue's.
    @Test func withoutTheCacheFolderTheDateIsUnknown() async throws {
        try write("prefix/.git/FETCH_HEAD", Self.newer)
        let bin = folder.appending(path: "prefix/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let brew = try FakeBrew("exit 1")
        let link = bin.appending(path: "brew")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: brew.url)

        #expect(await BrewClient(executable: link).lastSuccessfulUpdate(settings: nil) == nil)
        withExtendedLifetime(brew) {}
    }
}
