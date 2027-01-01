// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct InstalledApp: Sendable {
    public let bundleID: String?
    public let url: URL
    public let name: String
    public let isRunning: Bool

    init(bundleID: String?, path: String, shownName: String?, isRunning: Bool) {
        self.bundleID = bundleID
        self.url = URL(filePath: path, directoryHint: .isDirectory)
        self.isRunning = isRunning
        let shown = shownName?.withoutAppExtension ?? ""
        name = shown.isEmpty ? url.lastPathComponent.withoutAppExtension : shown
    }

    public var id: String { LauncherResult.appID(bundleID: bundleID, fileName: url.lastPathComponent) }

    public var result: LauncherResult { .app(bundleID: bundleID, fileName: url.lastPathComponent) }

    public var launcherItem: LauncherItem {
        LauncherItem(id: id, title: name, otherNames: [url.lastPathComponent.withoutAppExtension])
    }
}

extension String {
    private static let appExtension = ".app"

    var hasAppExtension: Bool { lowercased().hasSuffix(Self.appExtension) }

    var withoutAppExtension: String {
        hasAppExtension ? String(dropLast(Self.appExtension.count)) : self
    }
}
