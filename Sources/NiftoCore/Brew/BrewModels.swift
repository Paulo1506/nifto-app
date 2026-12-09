// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A Homebrew package is either a formula (command-line tool, library)
/// or a cask (macOS app, font, driver).
public enum BrewPackageKind: String, Sendable, Hashable, CaseIterable {
    case formula
    case cask

    /// The flag that restricts a brew command to this kind.
    public var flag: String {
        switch self {
        case .formula: "--formula"
        case .cask: "--cask"
        }
    }
}

/// Names a package for a command: its full name and its kind.
public struct BrewPackageRef: Sendable, Hashable {
    public let name: String
    public let kind: BrewPackageKind

    public init(name: String, kind: BrewPackageKind) {
        self.name = name
        self.kind = kind
    }
}

/// A package as reported by `brew info --json=v2` (installed, or found by a search).
public struct BrewPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }
    public var ref: BrewPackageRef { BrewPackageRef(name: name, kind: kind) }

    public let kind: BrewPackageKind
    /// Full name, used to run commands (may include a tap prefix).
    public let name: String
    /// Human-friendly name (casks have one, e.g. "Android Studio").
    public let displayName: String
    public let summary: String?
    public let installedVersion: String
    public let latestVersion: String?
    public let isOutdated: Bool
    public let isPinned: Bool
    /// `false` for formulae installed only as a dependency of another one.
    public let installedOnRequest: Bool
    public let homepage: URL?
    /// Where a cask put its apps (e.g. "/Applications/Android Studio.app"), to measure them.
    /// Empty for formulae.
    public let appPaths: [String]

    public init(
        kind: BrewPackageKind,
        name: String,
        displayName: String,
        summary: String?,
        installedVersion: String,
        latestVersion: String?,
        isOutdated: Bool,
        isPinned: Bool,
        installedOnRequest: Bool,
        homepage: URL?,
        appPaths: [String] = []
    ) {
        self.kind = kind
        self.name = name
        self.displayName = displayName
        self.summary = summary
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.isOutdated = isOutdated
        self.isPinned = isPinned
        self.installedOnRequest = installedOnRequest
        self.homepage = homepage
        self.appPaths = appPaths
    }
}

/// A package with a newer version available, from `brew outdated --json=v2`.
public struct BrewOutdatedPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }

    public let kind: BrewPackageKind
    public let name: String
    public let installedVersions: [String]
    public let currentVersion: String
    public let isPinned: Bool

    public init(
        kind: BrewPackageKind, name: String, installedVersions: [String], currentVersion: String, isPinned: Bool
    ) {
        self.kind = kind
        self.name = name
        self.installedVersions = installedVersions
        self.currentVersion = currentVersion
        self.isPinned = isPinned
    }
}

/// One file or folder `brew cleanup --dry-run` would remove.
public struct BrewCleanupItem: Sendable, Hashable {
    public let path: String
    /// Readable size reported by brew, e.g. "96MB".
    public let size: String?

    public init(path: String, size: String?) {
        self.path = path
        self.size = size
    }

    /// An old version left in the Cellar or the Caskroom, e.g. node 24.9.0.
    /// `nil` for a downloaded file in the cache.
    public var oldVersion: (name: String, version: String)? {
        let parts = path.split(separator: "/").map(String.init)
        guard let index = parts.lastIndex(where: { $0 == "Cellar" || $0 == "Caskroom" }),
            parts.count > index + 2
        else { return nil }
        return (parts[index + 1], parts[index + 2])
    }
}

/// What `brew cleanup --dry-run` says it would do.
public struct BrewCleanupPreview: Sendable, Hashable {
    public let items: [BrewCleanupItem]
    /// Readable total reported by brew, e.g. "1.2GB". `nil` when nothing to free.
    public let freedSpace: String?

    public init(items: [BrewCleanupItem], freedSpace: String?) {
        self.items = items
        self.freedSpace = freedSpace
    }

    public var itemCount: Int { items.count }
    public var oldVersions: [BrewCleanupItem] { items.filter { $0.oldVersion != nil } }
    public var cachedFiles: [BrewCleanupItem] { items.filter { $0.oldVersion == nil } }
}

/// Search results, split by kind.
public struct BrewSearchResults: Sendable, Hashable {
    public let formulae: [String]
    public let casks: [String]

    public init(formulae: [String], casks: [String]) {
        self.formulae = formulae
        self.casks = casks
    }

    public var isEmpty: Bool { formulae.isEmpty && casks.isEmpty }
}
