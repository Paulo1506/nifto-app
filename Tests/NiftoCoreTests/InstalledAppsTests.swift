// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("InstalledApps")
struct InstalledAppsTests {
    private let folder: AppFolder

    init() throws { folder = try AppFolder() }

    private func read(
        _ folders: [String] = ["Applications"], disk: FakeAppDisk = FakeAppDisk(),
        workspace: FakeAppWorkspace = FakeAppWorkspace()
    ) async -> [InstalledApp] {
        await InstalledApps(places: folder.places(folders), disk: disk, workspace: workspace).read()
    }

    private func running(_ path: String, name: String? = nil, id: String?, isRegular: Bool = true) -> RunningApp {
        RunningApp(name: name, bundleID: id, url: URL(filePath: path), isRegular: isRegular)
    }

    @Test func foldersAreReadInThisOrder() {
        #expect(
            AppPlaces.standard.folders == [
                "/Applications", "/System/Applications", NSHomeDirectory() + "/Applications",
                "/System/Library/CoreServices/Applications",
            ])
    }

    @Test func oneLevelOfSubfoldersIsRead() async throws {
        try folder.makeApp("Applications/A.app")
        try folder.makeApp("Applications/Sub/B.app")
        try folder.makeApp("Applications/Sub/Deep/C.app")

        #expect(await read().map(\.name) == ["A", "B"])
    }

    @Test func appsInsideABundleAreNotListed() async throws {
        try folder.makeApp("Applications/A.app")
        try folder.makeApp("Applications/A.app/D.app")
        try folder.makeApp("Applications/A.app/Contents/Applications/D.app")
        try folder.makeApp("Applications/Other.bundle/D.app")

        #expect(await read().map(\.name) == ["A"])
    }

    @Test func twoFileNamesWithOneBundleIDAreTwoApps() async throws {
        try folder.makeApp("Applications/Xcode.app", id: "com.apple.dt.Xcode")
        try folder.makeApp("Applications/Xcode-beta.app", id: "com.apple.dt.Xcode")

        let apps = await read()

        #expect(
            Set(apps.map(\.id)) == ["app:com.apple.dt.Xcode/Xcode.app", "app:com.apple.dt.Xcode/Xcode-beta.app"])
        #expect(apps.map(\.id) == apps.map(\.result.countedID))
        #expect(
            Set(apps.map(\.url.path)) == [
                folder.path("Applications/Xcode.app"), folder.path("Applications/Xcode-beta.app"),
            ])
    }

    @Test(arguments: [("accepted/A.app", "accepted"), (nil, "Applications"), ("refused/A.app", "Applications")])
    func twoCopiesAreOneApp(_ opened: String?, _ listed: String) async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.makeApp("accepted/A.app", id: "a")
        let workspace = FakeAppWorkspace(defaults: opened.map { ["a": folder.path($0)] } ?? [:])

        let apps = await read(["Applications", "accepted"], workspace: workspace)

        #expect(apps.map(\.url.path) == [folder.path("\(listed)/A.app")])
    }

    enum BadInfo: CaseIterable {
        case missing, unreadable, notAList, emptyID, numberID
    }

    @Test(arguments: BadInfo.allCases)
    func withoutABundleIDTheFileNameIsTheID(_ info: BadInfo) async throws {
        let app = "Applications/A.app"
        switch info {
        case .missing:
            try folder.makeApp(app)
            try folder.remove("\(app)/Contents/Info.plist")
        case .unreadable:
            try folder.makeApp(app, id: "a")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0], ofItemAtPath: folder.path("\(app)/Contents/Info.plist"))
        case .notAList: try folder.write(Data("{{{".utf8), asInfoOf: app)
        case .emptyID: try folder.makeApp(app, id: "")
        case .numberID: try folder.makeApp(app, id: 12)
        }

        let apps = await read()

        #expect(apps.map(\.id) == ["app:/A.app"])
        #expect(apps.map(\.bundleID) == [nil])
        #expect(apps.map(\.name) == ["A"])
    }

    @Test(arguments: [false, true])
    func aFolderThatCannotBeReadHidesNoOther(_ exists: Bool) async throws {
        try folder.makeApp("Applications/A.app")
        if exists {
            try folder.makeApp("closed/B.app")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path("closed"))
        }
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path("closed"))
        }

        #expect(await read(["closed", "Applications"]).map(\.name) == ["A"])
    }

    @Test func whatTheFinderHidesIsNotListed() async throws {
        try folder.makeApp("Applications/.Dot.app")
        try folder.makeApp("Applications/Hidden.app")
        var hidden = URL(filePath: folder.path("Applications/Hidden.app"))
        var values = URLResourceValues()
        values.isHidden = true
        try hidden.setResourceValues(values)
        try Data().write(to: URL(filePath: folder.path("Applications/File.app")))
        try folder.makeApp("Applications/Y.APP")

        let apps = await read()

        #expect(apps.map(\.id) == ["app:/Y.APP"])
        #expect(apps.map(\.name) == ["Y"])
    }

    @Test func runningAppsAreMarkedOrAdded() async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.makeApp("Applications/B.app", id: "b")
        let outside = "/Volumes/Disk/C.app"
        let disk = FakeAppDisk()
        let workspace = FakeAppWorkspace(running: [
            running("/elsewhere/A.app", name: "Other A", id: "a"),
            running(outside, name: "See.app", id: "c"),
            running(outside, name: "See.app", id: "c"),
            running("/Volumes/Disk/Agent.app", name: "Agent", id: "agent", isRegular: false),
            running("/Volumes/Disk/tool", name: "tool", id: nil),
            RunningApp(name: "no place", bundleID: "none", url: nil, isRegular: true),
        ])

        let apps = await read(disk: disk, workspace: workspace)

        #expect(apps.map(\.id) == ["app:a/A.app", "app:b/B.app", "app:c/C.app"])
        #expect(apps.map(\.name) == ["A", "B", "See"])
        #expect(apps.map(\.isRunning) == [true, false, true])
        #expect(apps.first?.url.path == folder.path("Applications/A.app"))
        #expect(!disk.read.contains { $0.hasPrefix("/Volumes") || $0.hasPrefix("/elsewhere") })
    }

    @Test func aRunningAppWithoutABundleIDIsMarked() async throws {
        try folder.makeApp("Applications/A.app", id: "")
        let workspace = FakeAppWorkspace(running: [running(folder.path("Applications/A.app"), id: "")])

        let apps = await read(workspace: workspace)

        #expect(apps.map(\.id) == ["app:/A.app"])
        #expect(apps.map(\.isRunning) == [true])
    }

    @Test(arguments: [false, true])
    func safariAndTheFinderAreAskedFor(_ isRunning: Bool) async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.makeApp("accepted/Safari.app", id: "com.apple.Safari")
        try folder.makeApp("accepted/Finder.app", id: "com.apple.finder")
        let safari = folder.path("accepted/Safari.app")
        let workspace = FakeAppWorkspace(
            defaults: ["com.apple.Safari": safari, "com.apple.finder": folder.path("accepted/Finder.app")],
            running: isRunning ? [running(safari, name: "Process", id: "com.apple.Safari")] : [])

        let apps = await read(workspace: workspace)

        #expect(
            apps.map(\.id).sorted() == [
                "app:a/A.app", "app:com.apple.Safari/Safari.app", "app:com.apple.finder/Finder.app",
            ])
        #expect(apps.first { $0.name == "Safari" }?.isRunning == isRunning)
    }

    @Test func safariOnAnotherDiskIsNotRead() async throws {
        let disk = FakeAppDisk()
        let workspace = FakeAppWorkspace(defaults: ["com.apple.Safari": "/Volumes/Disk/Safari.app"])

        #expect(await read(disk: disk, workspace: workspace).isEmpty)
        #expect(!disk.read.contains { $0.hasPrefix("/Volumes") })
    }

    @Test(arguments: [
        ("Calculatrice", "Other", "Calculatrice"), ("Calculatrice.app", nil, "Calculatrice"),
        (nil, "Calcolatrice.app", "Calcolatrice"), ("Calculator", "Calculatrice", "Calculatrice"),
        ("Calculator.app", "Calculatrice", "Calculatrice"), ("", "Calcolatrice", "Calcolatrice"),
        (nil, nil, "Calculator"),
    ])
    func bothNamesAreFound(_ metadata: String?, _ display: String?, _ shown: String) async throws {
        try folder.makeApp("Applications/Calculator.app")
        let path = folder.path("Applications/Calculator.app")
        let disk = FakeAppDisk(
            metadataNames: metadata.map { [path: $0] } ?? [:], displayNames: display.map { [path: $0] } ?? [:])

        let apps = await read(disk: disk)

        #expect(apps.map(\.name) == [shown])
        let search = LauncherSearch(apps.map(\.launcherItem))
        for typed in [shown, "Calculator"] {
            #expect(search.ids(matching: typed, counts: [:], running: []) == ["app:/Calculator.app"])
        }
        #expect(search.ids(matching: ".app", counts: [:], running: []).isEmpty)
    }

    @Test func eachReadingStartsAgain() async throws {
        try folder.makeApp("Applications/A.app", id: "a")
        try folder.makeApp("Applications/Same.app", id: "before")
        let installed = InstalledApps(places: folder.places(), disk: LiveAppDisk(), workspace: FakeAppWorkspace())
        #expect(Set(await installed.read().map(\.id)) == ["app:a/A.app", "app:before/Same.app"])

        try folder.remove("Applications/A.app")
        try folder.makeApp("Applications/E.app", id: "e")
        try folder.remove("Applications/Same.app")
        try folder.makeApp("Applications/Same.app", id: "after")

        #expect(Set(await installed.read().map(\.id)) == ["app:e/E.app", "app:after/Same.app"])
    }

    @Test func aCancelledCallerDoesNotStopTheReading() async throws {
        try folder.makeApp("Applications/A.app")
        let gate = DispatchSemaphore(value: 0)
        let disk = FakeAppDisk(gate: gate)
        let installed = InstalledApps(places: folder.places(), disk: disk, workspace: FakeAppWorkspace())
        let caller = Task { await installed.read() }
        try #require(try await waitUntil { disk.readings == 1 })

        caller.cancel()
        gate.signal()
        _ = await caller.value

        #expect(installed.last.map(\.name) == ["A"])
    }

    /// The second caller may come late on a slow machine: the test then proves less, but does not fail.
    @Test func aSecondReadingJoinsTheFirst() async throws {
        try folder.makeApp("Applications/A.app")
        let gate = DispatchSemaphore(value: 0)
        let disk = FakeAppDisk(gate: gate)
        let installed = InstalledApps(places: folder.places(), disk: disk, workspace: FakeAppWorkspace())
        async let first = installed.read()
        try #require(try await waitUntil { disk.readings == 1 })
        async let second = installed.read()

        let startedAgain = try await waitUntil(attempts: 50) { disk.readings == 2 }
        gate.signal()
        gate.signal()

        #expect(!startedAgain)
        #expect(await first.map(\.name) == ["A"])
        #expect(await second.map(\.name) == ["A"])
    }

    @MainActor
    @Test func theMainActorAnswersDuringAReading() async throws {
        try folder.makeApp("Applications/A.app")
        let gate = DispatchSemaphore(value: 0)
        let disk = FakeAppDisk(gate: gate)
        let installed = InstalledApps(places: folder.places(), disk: disk, workspace: FakeAppWorkspace())
        async let apps = installed.read()

        try #require(try await waitUntil { disk.readings == 1 })
        #expect(installed.last.isEmpty)
        gate.signal()

        #expect(await apps.count == 1)
        #expect(!disk.gaveUp)
    }

    /// As many readings as there are threads for the Swift tasks: this test could not go on if they held them.
    @Test func aSlowDiskLeavesTheSwiftTasksTheirThreads() async throws {
        let gate = DispatchSemaphore(value: 0)
        let disks = (0..<ProcessInfo.processInfo.activeProcessorCount).map { _ in FakeAppDisk(gate: gate) }
        let readings = disks.map { disk in
            Task { [places = folder.places()] in
                await InstalledApps(places: places, disk: disk, workspace: FakeAppWorkspace()).read()
            }
        }

        let allStarted = try await waitUntil { disks.allSatisfy { $0.readings == 1 } }
        for _ in disks { gate.signal() }
        for reading in readings { _ = await reading.value }

        #expect(allStarted)
        #expect(!disks.contains { $0.gaveUp })
    }
}
