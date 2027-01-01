// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization

@testable import NiftoCore

/// A folder of its own for each test, where `Applications` is read and links may also lead to `accepted`.
final class AppFolder {
    let root: String

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "apps-\(UUID().uuidString)")
        for name in ["Applications", "accepted", "refused"] {
            try FileManager.default.createDirectory(
                at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        // The temporary folder is itself behind a link.
        root = try folder.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? folder.path
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func places(_ folders: [String] = ["Applications"]) -> AppPlaces {
        AppPlaces(
            folders: folders.map(path), otherLinkTargets: [path("accepted")] + AppPlaces.standardLinkTargets)
    }

    func path(_ relative: String) -> String { "\(root)/\(relative)" }

    func makeApp(_ relative: String, id: Any? = nil) throws {
        try write(
            PropertyListSerialization.data(
                fromPropertyList: id.map { ["CFBundleIdentifier": $0] } ?? [:], format: .xml, options: 0),
            asInfoOf: relative)
    }

    func write(_ info: Data, asInfoOf relative: String) throws {
        let contents = URL(filePath: path(relative)).appending(path: "Contents")
        try FileManager.default.createDirectory(
            at: contents.appending(path: "Resources/fr.lproj"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try Data().write(to: contents.appending(path: "MacOS/main"))
        try info.write(to: contents.appending(path: "Info.plist"))
    }

    func link(_ relative: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path(relative), withDestinationPath: target)
    }

    func alias(_ relative: String, to target: String) throws {
        let bookmark = try URL(filePath: path(target)).bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(bookmark, to: URL(filePath: path(relative)))
    }

    func remove(_ relative: String) throws { try FileManager.default.removeItem(atPath: path(relative)) }
}

/// The real disk, with the names macOS would show, and a note of what is read.
final class FakeAppDisk: AppDisk {
    private struct State {
        var read: [String] = []
        var listed: [String] = []
        var readings = 0
        var gaveUp = false
    }

    private let disk = LiveAppDisk()
    private let metadataNames: [String: String]
    private let displayNames: [String: String]
    private let gate: DispatchSemaphore?
    private let state = Mutex(State())

    init(metadataNames: [String: String] = [:], displayNames: [String: String] = [:], gate: DispatchSemaphore? = nil) {
        self.metadataNames = metadataNames
        self.displayNames = displayNames
        self.gate = gate
    }

    var read: [String] { state.withLock { $0.read } }
    var listed: [String] { state.withLock { $0.listed } }
    var readings: Int { state.withLock { $0.readings } }
    /// The gate was not opened in time: what should open it was held by the reading.
    var gaveUp: Bool { state.withLock { $0.gaveUp } }

    private func note(_ path: String) { state.withLock { $0.read.append(path) } }

    func visibleNames(in folder: AcceptedPath) -> [String]? {
        note(folder.path)
        state.withLock { $0.listed.append(folder.path) }
        if let gate {
            state.withLock { $0.readings += 1 }
            if gate.wait(timeout: .now() + 5) == .timedOut { state.withLock { $0.gaveUp = true } }
            if Task.isCancelled { return nil }
        }
        return disk.visibleNames(in: folder)
    }

    func item(at path: String) -> DiskItem? {
        note(path)
        return disk.item(at: path)
    }

    func linkNames(in folder: AcceptedPath) -> [String]? {
        note(folder.path)
        return disk.linkNames(in: folder)
    }

    func bundleID(in info: AcceptedPath) -> String? {
        note(info.path)
        return disk.bundleID(in: info)
    }

    func metadataName(of app: AcceptedPath) -> String? {
        note(app.path)
        return metadataNames[app.path]
    }

    func displayName(of app: AcceptedPath) -> String? {
        note(app.path)
        return displayNames[app.path]
    }
}

struct FakeAppWorkspace: AppWorkspace {
    var defaults: [String: String] = [:]
    var running: [RunningApp] = []

    func defaultApp(bundleID: String) -> URL? { defaults[bundleID].map { URL(filePath: $0) } }
    func runningApps() -> [RunningApp] { running }
}
