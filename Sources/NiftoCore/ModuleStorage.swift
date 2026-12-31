// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct ModuleStorage: Sendable {
    private let bundleFolder: URL

    public init(applicationSupport: URL, bundleID: String) {
        bundleFolder = applicationSupport.appending(path: bundleID, directoryHint: .isDirectory)
    }

    func path(for moduleID: String) -> URL? {
        guard !["", ".", ".."].contains(moduleID), !moduleID.contains("/") else { return nil }
        return bundleFolder.appending(path: moduleID, directoryHint: .isDirectory)
    }

    public func directory(for moduleID: String) throws -> URL {
        guard let folder = path(for: moduleID) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }
}
