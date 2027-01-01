// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum LauncherResult: Sendable {
    case app(bundleID: String?, fileName: String)
    case command(id: String)
    case link(UUID)
    case settingsPane(extensionID: String)
    case emoji(String)
    case file
    case folder
    case calculation
    case conversion

    /// Saved in the settings: a changed id loses its count.
    public var countedID: String? {
        switch self {
        case .app(let bundleID, let fileName): Self.appID(bundleID: bundleID, fileName: fileName)
        case .command(let id): "command:\(id)"
        case .link(let id): "link:\(id.uuidString)"
        case .settingsPane(let extensionID): "pane:\(extensionID)"
        case .emoji(let characters): "emoji:\(characters)"
        // Privacy: an id here would keep what the user typed or works on.
        case .file, .folder, .calculation, .conversion: nil
        }
    }

    static func appID(bundleID: String?, fileName: String) -> String { "app:\(bundleID ?? "")/\(fileName)" }
}
