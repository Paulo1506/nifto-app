// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("AppLinks")
struct AppLinksTests {
    private let folder: AppFolder
    private let disk = FakeAppDisk()

    init() throws { folder = try AppFolder() }

    private func read(_ folders: [String] = ["Applications"]) async -> [String] {
        let installed = InstalledApps(places: folder.places(folders), disk: disk, workspace: FakeAppWorkspace())
        return await installed.read().map(\.url.path)
    }

    enum Link: CaseIterable {
        case absolute, relative, alias, toAFolder, aliasToAFolder, toALink, inASubfolder
    }

    @Test(arguments: Link.allCases)
    func aLinkToAnAcceptedPlaceIsOpenedAtItsTarget(_ link: Link) async throws {
        try folder.makeApp("accepted/Sub/B.app", id: "b")
        let target = "accepted/Sub/B.app"
        switch link {
        case .absolute: try folder.link("Applications/A.app", to: folder.path(target))
        case .relative: try folder.link("Applications/A.app", to: "./../\(target)")
        case .alias: try folder.alias("Applications/A", to: target)
        case .toAFolder: try folder.link("Applications/Sub", to: folder.path("accepted/Sub"))
        case .aliasToAFolder: try folder.alias("Applications/Sub", to: "accepted/Sub")
        case .toALink:
            try folder.link("accepted/Current", to: "Sub")
            try folder.link("Applications/A.app", to: folder.path("accepted/Current/B.app"))
        case .inASubfolder:
            try FileManager.default.createDirectory(
                atPath: folder.path("Applications/Sub"), withIntermediateDirectories: false)
            try folder.link("Applications/Sub/A.app", to: folder.path(target))
        }

        #expect(await read() == [folder.path(target)])
    }

    @Test func aLinkAndItsTargetAreOneApp() async throws {
        try folder.makeApp("Applications/B.app")
        try folder.link("Applications/A.app", to: "B.app")

        #expect(await read() == [folder.path("Applications/B.app")])
    }

    @Test(arguments: [
        "/Volumes/Disk/A.app", "/volumes/Disk/A.app", "/home/me/A.app", "/System/Volumes/Data/Volumes/Disk/A.app",
        "/System/volumes/Data/Volumes/Disk/A.app",
    ])
    func aLinkToAnotherDiskIsNotRead(_ target: String) async throws {
        try folder.link("Applications/A.app", to: target)

        #expect(await read().isEmpty)
        #expect(disk.read.allSatisfy { ["/System", "/System/Volumes"].contains($0) || $0.hasPrefix("/private") })
    }

    enum Inside: String, CaseIterable {
        case contents = "Contents"
        case info = "Contents/Info.plist"
        case resources = "Contents/Resources"
        case executableFolder = "Contents/MacOS"
        case executable = "Contents/MacOS/main"
        case language = "Contents/Resources/fr.lproj"
    }

    @Test(arguments: Inside.allCases)
    func aLinkInsideAnAppIsNotReadEither(_ link: Inside) async throws {
        try folder.makeApp("refused/X.app", id: "leaked")
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.remove("Applications/A.app/\(link.rawValue)")
        try folder.link("Applications/A.app/\(link.rawValue)", to: folder.path("refused/X.app/\(link.rawValue)"))
        let app = folder.path("Applications/A.app")
        let named = FakeAppDisk(metadataNames: [app: "Asked"], displayNames: [app: "Asked"])

        let apps = await InstalledApps(places: folder.places(), disk: named, workspace: FakeAppWorkspace()).read()

        #expect(apps.map(\.id) == [link == .contents || link == .info ? "app:/A.app" : "app:a/A.app"])
        #expect(apps.map(\.name) == ["A"])
        #expect(!named.read.contains { $0.hasPrefix(folder.path("refused")) })
    }

    @Test func anAppThatHidesItsBundleIDIsListedOnceWhileItRuns() async throws {
        try folder.makeApp("Applications/A.app")
        try folder.remove("Applications/A.app/Contents/Info.plist")
        try folder.link("Applications/A.app/Contents/Info.plist", to: folder.path("refused/Info.plist"))
        let running = RunningApp(
            name: "A", bundleID: "a", url: URL(filePath: folder.path("Applications/A.app")), isRegular: true)

        let apps = await InstalledApps(
            places: folder.places(), disk: disk, workspace: FakeAppWorkspace(running: [running])
        ).read()

        #expect(apps.map(\.id) == ["app:a/A.app"])
        #expect(apps.map(\.isRunning) == [true])
    }

    @Test(arguments: ["Applications/A.app", "Applications/Sub/A.app"])
    func theCopyThatRunsIsTheOneListed(_ opened: String) async throws {
        try folder.makeApp("Applications/A.app")
        try folder.makeApp("Applications/Sub/A.app")
        let running = RunningApp(name: "A", bundleID: nil, url: URL(filePath: folder.path(opened)), isRegular: true)

        let apps = await InstalledApps(
            places: folder.places(), disk: disk, workspace: FakeAppWorkspace(running: [running])
        ).read()

        #expect(apps.map(\.url.path) == [folder.path(opened)])
        #expect(apps.map(\.isRunning) == [true])
    }

    @Test func aFolderThatCannotBeListedLeavesTheFileName() async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        let resources = folder.path("Applications/A.app/Contents/Resources")
        try #require(chmod(resources, 0o111) == 0)
        // Else the folder of the test could not be deleted.
        defer { chmod(resources, 0o755) }
        let named = FakeAppDisk(displayNames: [folder.path("Applications/A.app"): "Asked"])

        let apps = await InstalledApps(places: folder.places(), disk: named, workspace: FakeAppWorkspace()).read()

        #expect(apps.map(\.name) == ["A"])
    }

    @Test func aLinkThatStaysInTheAppKeepsItsName() async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.link("Applications/A.app/Contents/Resources/Base.lproj", to: "fr.lproj")
        let named = FakeAppDisk(displayNames: [folder.path("Applications/A.app"): "Asked"])

        let apps = await InstalledApps(places: folder.places(), disk: named, workspace: FakeAppWorkspace()).read()

        #expect(apps.map(\.name) == ["Asked"])
    }

    @Test(arguments: [("accepted", "Asked"), ("refused", "A")])
    func anIPhoneAppIsReadInItsWrapper(_ language: String, name: String) async throws {
        let inner = "Applications/A.app/Wrapper/Inner.app"
        try FileManager.default.createDirectory(atPath: folder.path(inner), withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "phone"], format: .binary, options: 0)
        try info.write(to: URL(filePath: folder.path("\(inner)/Info.plist")))
        try folder.link("Applications/A.app/WrappedBundle", to: "Wrapper/Inner.app")
        try folder.link("\(inner)/en.lproj", to: folder.path(language))
        let named = FakeAppDisk(displayNames: [folder.path("Applications/A.app"): "Asked"])

        let apps = await InstalledApps(places: folder.places(), disk: named, workspace: FakeAppWorkspace()).read()

        #expect(apps.map(\.id) == ["app:phone/A.app"])
        #expect(apps.map(\.name) == [name])
    }

    @Test func aPipeIsNotRead() throws {
        let pipe = folder.path("Applications/pipe")
        try #require(mkfifo(pipe, 0o600) == 0)

        #expect(LiveAppDisk().item(at: pipe) == nil)
    }

    /// Never the real disk: a place accepted by mistake would make macOS ask the user.
    private struct OneLink: AppDisk {
        let target: String

        func item(at path: String) -> DiskItem? { path == "/Applications/A.app" ? .link(to: target) : .package }
        func visibleNames(in folder: AcceptedPath) -> [String]? { nil }
        func linkNames(in folder: AcceptedPath) -> [String]? { nil }
        func bundleID(in info: AcceptedPath) -> String? { nil }
        func metadataName(of app: AcceptedPath) -> String? { nil }
        func displayName(of app: AcceptedPath) -> String? { nil }
    }

    @Test(arguments: [
        "/Applications", "/System/Applications", NSHomeDirectory() + "/Applications", "/opt/homebrew", "/usr/local",
        "/nix", "/Library", "/System/Library", "/System/Volumes/Preboot/Cryptexes",
    ])
    func aLinkMayLeadToThesePlaces(_ place: String) {
        let target = "\(place)/Sub/B.app"

        #expect(AppPlaces.standard.resolve("/Applications/A.app", on: OneLink(target: target))?.path == target)
    }

    @Test(arguments: [
        NSHomeDirectory(), NSHomeDirectory() + "/Documents", NSHomeDirectory() + "/Desktop",
        NSHomeDirectory() + "/Downloads", NSHomeDirectory() + "/Library", "/Users/Shared", "/Volumes/Disk",
        "/volumes/Disk",
        "/home/me", "/Network", "/opt", "/usr", "/private/tmp", "/System", "/System/Volumes/Data",
        "/System/volumes/Data/Volumes/Disk", "/System/Volumes/Preboot",
    ])
    func aLinkMayNotLeadToThesePlaces(_ place: String) {
        #expect(AppPlaces.standard.resolve("/Applications/A.app", on: OneLink(target: "\(place)/B.app")) == nil)
    }

    enum Refused: CaseIterable {
        case direct, throughALink, parentAfterALink, parentAfterAnAccent, alias, linkToAFolder
    }

    @Test(arguments: Refused.allCases)
    func aLinkOutOfTheAcceptedPlacesIsNotRead(_ link: Refused) async throws {
        try folder.makeApp("refused/Sub/A.app")
        let refused = folder.path("refused/Sub/A.app")
        switch link {
        case .direct: try folder.link("Applications/A.app", to: refused)
        case .throughALink:
            try folder.link("accepted/Middle", to: folder.path("refused"))
            try folder.link("Applications/A.app", to: folder.path("accepted/Middle/Sub/A.app"))
        case .parentAfterALink: try folder.link("Applications/A.app", to: "../accepted/../refused/Sub/A.app")
        case .parentAfterAnAccent:
            try folder.makeApp("refused/\u{301}Sub/A.app")
            try folder.link("accepted/Middle", to: folder.path("refused"))
            try folder.link("Applications/A.app", to: folder.path("accepted/Middle/\u{301}Sub/A.app"))
        case .alias: try folder.alias("Applications/A", to: "refused/Sub/A.app")
        case .linkToAFolder: try folder.link("Applications/Sub", to: folder.path("refused/Sub"))
        }

        #expect(await read().isEmpty)
        #expect(!disk.read.contains { $0.hasPrefix(folder.path("refused")) || $0.contains("Middle/") })
    }

    /// ".." leaves the folder a link leads to, not the one that holds the link.
    @Test func aParentIsTheOneOfTheTarget() async throws {
        try folder.makeApp("accepted/A.app", id: "wrong")
        try folder.makeApp("accepted/One/A.app", id: "right")
        try FileManager.default.createDirectory(
            atPath: folder.path("accepted/One/Two"), withIntermediateDirectories: false)
        try folder.link("accepted/Link", to: "One/Two")
        try folder.link("Applications/A.app", to: folder.path("accepted/Link/../A.app"))

        #expect(await read() == [folder.path("accepted/One/A.app")])
    }

    @Test(.timeLimit(.minutes(1)))
    func aLoopEnds() async throws {
        try folder.link("Applications/A.app", to: "B.app")
        try folder.link("Applications/B.app", to: "A.app")
        try folder.makeApp("Applications/C.app")

        #expect(await read() == [folder.path("Applications/C.app")])
    }

    /// A folder on the way to an accepted one is not accepted itself.
    @Test func aFolderAboveAnAcceptedOneIsNotListed() async throws {
        try folder.link("Applications/Up", to: folder.root)

        #expect(await read().isEmpty)
        #expect(disk.listed == [folder.path("Applications")])
    }

    @Test func aFolderToReadMayBeALink() async throws {
        try folder.makeApp("accepted/Sub/B.app")
        try folder.link("mine", to: "accepted/Sub")
        try folder.link("away", to: "/Volumes/Disk")

        #expect(await read(["away", "mine"]) == [folder.path("accepted/Sub/B.app")])
        #expect(!disk.read.contains { $0.hasPrefix("/Volumes") })
    }
}
