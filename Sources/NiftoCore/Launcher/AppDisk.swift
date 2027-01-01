// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum DiskItem: Equatable {
    case folder
    case package
    /// A symbolic link or an alias file.
    case link(to: String)
    case file
}

protocol AppDisk: Sendable {
    func visibleNames(in folder: AcceptedPath) -> [String]?
    /// What is at this path itself: the target of a link is not read.
    func item(at path: String) -> DiskItem?
    func linkNames(in folder: AcceptedPath) -> [String]?
    func bundleID(in info: AcceptedPath) -> String?
    func metadataName(of app: AcceptedPath) -> String?
    func displayName(of app: AcceptedPath) -> String?
}

struct LiveAppDisk: AppDisk {
    func visibleNames(in folder: AcceptedPath) -> [String]? {
        try? FileManager.default.contentsOfDirectory(
            at: URL(filePath: folder.path, directoryHint: .isDirectory), includingPropertiesForKeys: [],
            options: .skipsHiddenFiles
        ).map(\.lastPathComponent)
    }

    func item(at path: String) -> DiskItem? {
        let url = URL(filePath: path, directoryHint: .notDirectory)
        guard let isLink = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink else { return nil }
        if isLink {
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: path)).map { .link(to: $0) }
        }
        guard
            let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isPackageKey, .isAliasFileKey, .isRegularFileKey,
            ])
        else {
            return nil
        }
        if values.isDirectory == true { return values.isPackage == true ? .package : .folder }
        // Reading a pipe would never end.
        guard values.isRegularFile == true else { return nil }
        return values.isAliasFile == true ? aliasTarget(of: url).map { .link(to: $0) } : .file
    }

    /// Never resolved: resolving an alias reads its target, and may mount a disk.
    private func aliasTarget(of url: URL) -> String? {
        guard let bookmark = try? URL.bookmarkData(withContentsOf: url) else { return nil }
        return URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path
    }

    func linkNames(in folder: AcceptedPath) -> [String]? {
        try? FileManager.default.contentsOfDirectory(
            at: URL(filePath: folder.path, directoryHint: .isDirectory),
            includingPropertiesForKeys: [.isSymbolicLinkKey]
        ).filter { try $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true }
            .map(\.lastPathComponent)
    }

    func bundleID(in info: AcceptedPath) -> String? {
        // Not `Bundle`, that keeps its first answer for a path, nor Core Foundation, that follows links (macOS 27.0.1).
        guard let data = try? Data(contentsOf: URL(filePath: info.path, directoryHint: .notDirectory)),
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return list[kCFBundleIdentifierKey as String] as? String
    }

    func metadataName(of app: AcceptedPath) -> String? {
        NSMetadataItem(url: URL(filePath: app.path, directoryHint: .isDirectory))?
            .value(forAttribute: NSMetadataItemDisplayNameKey) as? String
    }

    func displayName(of app: AcceptedPath) -> String? {
        FileManager.default.displayName(atPath: app.path)
    }
}
