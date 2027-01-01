// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Made by `AppPlaces` only: what was not checked cannot be read.
struct AcceptedPath {
    let path: String
    let item: DiskItem

    fileprivate init(path: String, item: DiskItem) {
        self.path = path
        self.item = item
    }
}

struct AppPlaces: Sendable {
    private static let mostLinksInAPath = 32

    private struct Step {
        let name: String
        let item: DiskItem
    }

    let folders: [String]
    private let accepted: [[String]]

    static let standard = Self(
        folders: [
            "/Applications", "/System/Applications",
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path,
            "/System/Library/CoreServices/Applications",
        ],
        otherLinkTargets: standardLinkTargets)

    static let standardLinkTargets = [
        "/opt/homebrew", "/usr/local", "/nix", "/Library", "/System/Library",
        // Safari is there.
        "/System/Volumes/Preboot/Cryptexes",
    ]

    init(folders: [String], otherLinkTargets: [String]) {
        self.folders = folders
        accepted = (folders + otherLinkTargets).map(Self.names)
    }

    /// Follows the links of a path one by one. Nil as soon as one leaves the accepted places, before anything is read
    /// there: macOS would ask the user about Documents or another disk, and a network place may never answer.
    func resolve(_ path: String, on disk: some AppDisk) -> AcceptedPath? {
        var reached: [Step] = []
        var ahead = Array(Self.names(path).reversed())
        var linksLeft = Self.mostLinksInAPath
        while let name = ahead.popLast() {
            if name == ".." {
                _ = reached.popLast()
                continue
            }
            let names = reached.map(\.name) + [name]
            guard accepted.contains(where: { $0.starts(with: names) || names.starts(with: $0) }),
                let item = disk.item(at: Self.path(names))
            else { return nil }
            guard case .link(let target) = item else {
                reached.append(Step(name: name, item: item))
                continue
            }
            guard linksLeft > 0 else { return nil }
            linksLeft -= 1
            if target.utf8.first == UInt8(ascii: "/") { reached = [] }
            ahead += Self.names(target).reversed()
        }
        let names = reached.map(\.name)
        guard let last = reached.last, accepted.contains(where: { names.starts(with: $0) }) else { return nil }
        return AcceptedPath(path: Self.path(names), item: last.item)
    }

    /// Cut by bytes, as macOS does: an accent after a "/" makes one `Character` with it, and would hide a folder.
    private static func names(_ path: String) -> [String] {
        path.utf8.split(separator: UInt8(ascii: "/")).map { String(Substring($0)) }.filter { $0 != "." }
    }

    private static func path(_ names: [String]) -> String { "/" + names.joined(separator: "/") }
}
