// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("BrewClient")
struct BrewClientTests {

    @Test func locatesAppleSiliconFirst() {
        let client = BrewClient.locate { _ in true }
        #expect(client?.executable.path == "/opt/homebrew/bin/brew")
    }

    @Test func fallsBackToIntelLocation() {
        let client = BrewClient.locate { $0 == "/usr/local/bin/brew" }
        #expect(client?.executable.path == "/usr/local/bin/brew")
    }

    @Test func returnsNilWithoutBrew() {
        #expect(BrewClient.locate { _ in false } == nil)
    }

    @Test func environmentDisablesInteractivity() {
        let env = BrewClient(executable: URL(fileURLWithPath: "/opt/homebrew/bin/brew")).environment
        #expect(env["PATH"]?.hasPrefix("/opt/homebrew/bin:") == true)
        #expect(env["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        #expect(env["NONINTERACTIVE"] == "1")
    }

    /// Only Clean Up removes unused dependencies, after naming them: brew uninstall, cleanup and
    /// the periodic cleanup of an upgrade would otherwise remove them without asking.
    @Test func environmentStopsBrewRemovingDependenciesOnItsOwn() {
        let env = BrewClient(executable: URL(fileURLWithPath: "/opt/homebrew/bin/brew")).environment
        #expect(env["HOMEBREW_NO_AUTOREMOVE"] == "1")
    }

    @Test func commandsReceiveThatEnvironment() async throws {
        let brew = try FakeBrew(#"echo "$HOMEBREW_NO_AUTOREMOVE $HOMEBREW_NO_AUTO_UPDATE""#)
        let result = try await BrewClient(executable: brew.url).run(["uninstall", "wget"])
        #expect(result.standardOutput == "1 1\n")
        withExtendedLifetime(brew) {}
    }

    /// brew prints names only: the kind asked for says what they are.
    @Test(arguments: [(BrewPackageKind.formula, "node"), (.cask, "user/tap/x")])
    func dependentsAreReadOneKindAtATime(_ kind: BrewPackageKind, _ name: String) async throws {
        let brew = try FakeBrew(#"if [ "$3" = --cask ]; then echo user/tap/x; else echo node; fi"#)
        let dependents = try await BrewClient(executable: brew.url).dependents(of: "libuv", kind: kind)

        #expect(dependents == [BrewPackageRef(name: name, kind: kind)])
        #expect(brew.calls == ["uses --installed \(kind.flag) libuv"])
        withExtendedLifetime(brew) {}
    }

    /// `brew update` fetches Homebrew's git repository: its FETCH_HEAD dates the last update.
    /// The repository is the prefix on Apple Silicon, `<prefix>/Homebrew` on Intel.
    @Test(arguments: [".git", "Homebrew/.git"])
    func lastUpdateReadsTheRepositoryFetchDate(_ gitFolder: String) throws {
        let prefix = FileManager.default.temporaryDirectory.appending(path: "brew-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let client = BrewClient(executable: prefix.appending(path: "bin/brew"))
        #expect(client.lastUpdate == nil)

        let git = prefix.appending(path: gitFolder)
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Data().write(to: git.appending(path: "FETCH_HEAD"))
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: git.appending(path: "FETCH_HEAD").path)

        #expect(client.lastUpdate == date)
    }

    /// The size shown before an uninstall: the package's folder plus a cask's apps.
    @Test func diskUsageCountsThePackageFolderAndTheApps() throws {
        let prefix = FileManager.default.temporaryDirectory.appending(path: "brew-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let cellar = prefix.appending(path: "Caskroom/tool/1.0")
        let app = prefix.appending(path: "Apps/Tool.app/Contents")
        for folder in [cellar, app] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data(count: 100_000).write(to: cellar.appending(path: "file"))
        try Data(count: 300_000).write(to: app.appending(path: "binary"))
        let package = BrewPackage(
            kind: .cask, name: "tool", displayName: "Tool", summary: nil, installedVersion: "1.0",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil,
            appPaths: [prefix.appending(path: "Apps/Tool.app").path])
        let client = BrewClient(executable: prefix.appending(path: "bin/brew"))

        let size = client.diskUsage(of: package)

        // Allocated size: at least the bytes written, rounded up to whole disk blocks.
        #expect(size >= 400_000 && size < 500_000)
        #expect(DiskUsage.size(of: prefix.appending(path: "missing")) == 0)
    }
}
