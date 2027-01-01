// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct RunningApp: Sendable {
    let name: String?
    let bundleID: String?
    let url: URL?
    let isRegular: Bool

    public init(name: String?, bundleID: String?, url: URL?, isRegular: Bool) {
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.isRegular = isRegular
    }
}

public protocol AppWorkspace: Sendable {
    /// The copy macOS opens when several apps have this bundle id.
    func defaultApp(bundleID: String) -> URL?
    func runningApps() -> [RunningApp]
}

struct InstalledAppsReading {
    private struct FoundApp {
        let bundleID: String?
        let place: AcceptedPath
        let canAskItsName: Bool
    }

    /// Apps of macOS that are in none of the folders.
    private static let askedFor = ["com.apple.Safari", "com.apple.finder"]

    let places: AppPlaces
    let disk: any AppDisk
    let workspace: any AppWorkspace

    func apps() -> [InstalledApp] {
        var ids: [String] = []
        var copies: [String: [FoundApp]] = [:]
        let running = runningApps()
        let runningIDs = Set(running.map(\.id))
        let runningPaths = Set(running.map(\.url.path))
        for app in foundApps() {
            let id = LauncherResult.appID(bundleID: app.bundleID, fileName: Self.fileName(app.place.path))
            // Only the process tells which copy runs, and it may know a bundle id that could not be read.
            if app.bundleID == nil, runningIDs.contains(id) || runningPaths.contains(app.place.path) { continue }
            if copies[id] == nil { ids.append(id) }
            copies[id, default: []].append(app)
        }
        let installed = ids.compactMap { id in
            copies[id].flatMap(openedCopy).map { app in
                InstalledApp(
                    bundleID: app.bundleID, path: app.place.path, shownName: shownName(of: app),
                    isRunning: runningIDs.contains(id))
            }
        }
        var listed = Set(ids)
        return installed + running.filter { listed.insert($0.id).inserted }
    }

    private func foundApps() -> [FoundApp] {
        let asked = Self.askedFor.compactMap { id in
            workspace.defaultApp(bundleID: id).flatMap { places.resolve($0.path, on: disk) }
        }
        return (places.folders.flatMap(items) + asked).filter(isApp).map(foundApp)
    }

    private func items(in folder: String) -> [AcceptedPath] {
        guard let root = places.resolve(folder, on: disk) else { return [] }
        let items = items(in: root)
        return items + items.filter { $0.item == .folder }.flatMap { self.items(in: $0) }
    }

    private func items(in folder: AcceptedPath) -> [AcceptedPath] {
        (disk.visibleNames(in: folder) ?? []).sorted().compactMap {
            places.resolve("\(folder.path)/\($0)", on: disk)
        }
    }

    private func isApp(_ found: AcceptedPath) -> Bool { found.path.hasAppExtension && found.item != .file }

    private func foundApp(at app: AcceptedPath) -> FoundApp {
        // The second one is where an iPhone app keeps its contents.
        for (contents, others) in [("Contents", ["Contents/MacOS", "Contents/Resources"]), ("WrappedBundle", [])] {
            guard let info = places.resolve("\(app.path)/\(contents)/Info.plist", on: disk) else { continue }
            return FoundApp(
                bundleID: usable(disk.bundleID(in: info)), place: app,
                canAskItsName: ([contents] + others).allSatisfy { holdsNoRefusedLink("\(app.path)/\($0)") })
        }
        return FoundApp(bundleID: nil, place: app, canAskItsName: false)
    }

    /// To give the name of an app, macOS follows by itself the links placed directly in these folders (macOS 27.0.1).
    private func holdsNoRefusedLink(_ folder: String) -> Bool {
        guard let folder = places.resolve(folder, on: disk) else { return true }
        return disk.linkNames(in: folder)?.allSatisfy { places.resolve("\(folder.path)/\($0)", on: disk) != nil }
            ?? false
    }

    private func openedCopy(of copies: [FoundApp]) -> FoundApp? {
        guard copies.count > 1, let id = copies.first?.bundleID else { return copies.first }
        let opened = workspace.defaultApp(bundleID: id)?.path
        return copies.first { $0.place.path == opened } ?? copies.first
    }

    private func shownName(of app: FoundApp) -> String? {
        guard app.canAskItsName else { return nil }
        // With Spotlight turned off, macOS gives the file name here, whatever the user's language (macOS 27.3).
        if let name = disk.metadataName(of: app.place), !name.isEmpty,
            name.withoutAppExtension != Self.fileName(app.place.path).withoutAppExtension
        {
            return name
        }
        return disk.displayName(of: app.place)
    }

    private func runningApps() -> [InstalledApp] {
        workspace.runningApps().compactMap { app in
            guard app.isRegular, let path = app.url?.path, path.hasAppExtension else { return nil }
            return InstalledApp(bundleID: usable(app.bundleID), path: path, shownName: app.name, isRunning: true)
        }
    }

    private func usable(_ bundleID: String?) -> String? { bundleID?.isEmpty == true ? nil : bundleID }

    private static func fileName(_ path: String) -> String { URL(filePath: path).lastPathComponent }
}
