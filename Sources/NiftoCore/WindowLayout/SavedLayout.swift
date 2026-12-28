// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// The origin of the frames is the top-left corner of the screen with the menu bar, y growing down.
public struct SavedWindow: Codable, Equatable, Sendable {
    public let bundleID: String
    public let appName: String
    public let title: String
    public let frame: CGRect
    public let screenUUID: String?
    /// Without the menu bar and the Dock.
    public let screenFrame: CGRect
    /// 0 for the front window.
    public let order: Int

    public init(
        bundleID: String, appName: String, title: String, frame: CGRect, screenUUID: String?, screenFrame: CGRect,
        order: Int
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.frame = frame
        self.screenUUID = screenUUID
        self.screenFrame = screenFrame
        self.order = order
    }
}

public struct SavedLayout: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var windows: [SavedWindow]
    public var opensClosedApps: Bool
    public var shortcut: KeyCombo?

    public init(
        id: UUID = UUID(), name: String, windows: [SavedWindow], opensClosedApps: Bool = true,
        shortcut: KeyCombo? = nil
    ) {
        self.id = id
        self.name = name
        self.windows = windows
        self.opensClosedApps = opensClosedApps
        self.shortcut = shortcut
    }
}

extension SavedLayout: Codable {
    private static let currentVersion = 1

    private enum CodingKeys: String, CodingKey {
        case version, id, name, windows, opensClosedApps, shortcut
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: container, debugDescription: "Unknown version \(version)")
        }
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        windows = try container.decode([SavedWindow].self, forKey: .windows)
        opensClosedApps = try container.decode(Bool.self, forKey: .opensClosedApps)
        // A string that is not a shortcut does not make the whole layout unreadable: the user records it again.
        if let stored = try container.decodeIfPresent(String.self, forKey: .shortcut),
            case .combo(let combo) = StoredShortcut(storageString: stored)
        {
            shortcut = combo
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(windows, forKey: .windows)
        try container.encode(opensClosedApps, forKey: .opensClosedApps)
        try container.encodeIfPresent(
            shortcut.flatMap { StoredShortcut.combo($0).storageString }, forKey: .shortcut)
    }
}

extension [SavedLayout] {
    public var sortedByName: [SavedLayout] {
        sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
