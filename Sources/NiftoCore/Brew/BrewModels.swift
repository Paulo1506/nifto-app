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

    /// The name without its tap: "getsentry/tools/sentry-cli" → "sentry-cli". The Cellar and
    /// the Caskroom hold one folder per short name, whatever the tap.
    public static func shortName(_ name: String) -> String {
        name.split(separator: "/").last.map(String.init) ?? name
    }
}

extension Sequence<BrewPackageRef> {
    /// brew takes one kind per command (`--formula` or `--cask`): the names of each kind, in
    /// the order given, kinds with no package left out.
    public func byKind(
        _ order: [BrewPackageKind] = BrewPackageKind.allCases
    ) -> [(kind: BrewPackageKind, names: [String])] {
        order.compactMap { kind in
            let names = filter { $0.kind == kind }.map(\.name)
            return names.isEmpty ? nil : (kind, names)
        }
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
    /// What the details show beyond the list.
    public let details: BrewPackageDetails

    /// The version to show for an installed package. For a cask that updates itself, brew's
    /// record may lag behind the app's own updates: the app's own version is the real one.
    public var shownVersion: String {
        if details.updatesItself, let appVersion = details.appVersion { return appVersion }
        return installedVersion
    }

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
        appPaths: [String] = [],
        details: BrewPackageDetails = BrewPackageDetails()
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
        self.details = details
    }
}

/// Details of a package, all from the `brew info --json=v2` load the list already does.
public struct BrewPackageDetails: Sendable, Hashable {
    /// SPDX expression, e.g. "Apache-2.0 OR MIT". Formulae only.
    public var license: String?
    /// Notes brew prints after installing ("caveats").
    public var caveats: String?
    /// The formulae this package needs directly, as brew writes them: a cask's
    /// `depends_on` often leaves out the tap.
    public var dependencies: [String]
    /// From the install receipt; `nil` when brew does not say.
    public var installedAt: Date?
    /// A cask whose app updates itself (`auto_updates`): brew does not upgrade it by default.
    public var updatesItself: Bool
    /// The installed app's own version (`CFBundleShortVersionString`), for casks.
    public var appVersion: String?
    /// Names the package had before a rename: its folder in the Cellar may still use one.
    public var formerNames: [String]

    public init(
        license: String? = nil,
        caveats: String? = nil,
        dependencies: [String] = [],
        installedAt: Date? = nil,
        updatesItself: Bool = false,
        appVersion: String? = nil,
        formerNames: [String] = []
    ) {
        self.license = license
        self.caveats = caveats
        self.dependencies = dependencies
        self.installedAt = installedAt
        self.updatesItself = updatesItself
        self.appVersion = appVersion
        self.formerNames = formerNames
    }
}

/// An installed package `brew info` leaves out without a word, because brew refuses to load
/// it (e.g. its tap, or the name it was renamed to, is not trusted). `brew list` still has it.
public struct BrewHiddenPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(ref.kind.rawValue):\(ref.name)" }
    public let ref: BrewPackageRef
    /// brew's own explanation, without its "Error: " prefix. `nil` when brew gave none.
    public let reason: String?

    public init(ref: BrewPackageRef, reason: String?) {
        self.ref = ref
        self.reason = reason
    }

    /// Names listed by `brew list` that the loaded packages do not account for, compared by
    /// short name. A renamed formula's folder may keep its former name.
    public static func missingNames(listed: [String], loaded: [BrewPackage]) -> [String] {
        let known = Set(loaded.flatMap { [$0.name] + $0.details.formerNames }.map(BrewPackageRef.shortName))
        return listed.filter { !known.contains(BrewPackageRef.shortName($0)) }
    }
}

/// Finds the installed formula a dependency names. brew writes a dependency with its tap
/// ("user/tap/x") or without it ("x"): the exact name wins, then the short name.
public struct BrewDependencyLookup: Sendable {
    private let byName: [String: BrewPackage]
    private let byShortName: [String: BrewPackage]

    public init(_ packages: [BrewPackage]) {
        let formulae = packages.filter { $0.kind == .formula }
        byName = Dictionary(formulae.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        byShortName = Dictionary(
            formulae.map { (BrewPackageRef.shortName($0.name), $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func package(named name: String) -> BrewPackage? {
        byName[name] ?? byShortName[BrewPackageRef.shortName(name)]
    }

    /// For each installed formula, the names of the installed packages that depend on it
    /// directly, sorted. Informative only: brew still decides when uninstalling, and it also
    /// counts the packages that need one through another, and those it hides.
    public func dependents(in packages: [BrewPackage]) -> [String: [String]] {
        var result: [String: Set<String>] = [:]
        for package in packages {
            for dependency in package.details.dependencies {
                result[self.package(named: dependency)?.name ?? dependency, default: []].insert(package.name)
            }
        }
        return result.mapValues { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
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

    public func names(_ kind: BrewPackageKind) -> [String] {
        switch kind {
        case .formula: formulae
        case .cask: casks
        }
    }
}

/// What each of brew's two searches found. Kept apart, so a common word that matches many
/// names does not crowd out what only the descriptions find.
public struct BrewSearchMatches: Sendable, Hashable {
    public let byName: BrewSearchResults
    public let byDescription: BrewSearchResults

    public init(
        byName: BrewSearchResults, byDescription: BrewSearchResults
    ) {
        self.byName = byName
        self.byDescription = byDescription
    }

    /// Every name found for `kind`: by name first, then what only the descriptions found.
    public func all(_ kind: BrewPackageKind) -> [String] {
        byName.names(kind) + describedOnly(kind)
    }

    /// What the description search found and the name search did not. The name search writes a
    /// tap's formula with its tap, the description search by its short name when it is unique
    /// (`getsentry/tools/sentry-wizard`, `sentry-wizard`): the same package. Limit: brew's name
    /// search also looks at the tap's path, so a core `foo` found only by description would be
    /// taken for a tap's `foo` found only through its path. Only `brew info` knows full names.
    private func describedOnly(_ kind: BrewPackageKind) -> [String] {
        let names = byName.names(kind)
        let seen = Set(names).union(names.map(BrewPackageRef.shortName))
        return byDescription.names(kind).filter { !seen.contains($0) }
    }

    /// How many names found for `kind` `isWanted` keeps, by name and by description together.
    public func count(of kind: BrewPackageKind, where isWanted: (String) -> Bool) -> Int {
        all(kind).count(where: isWanted)
    }

    /// At most `limit` names found by name and `limit` found only by description, for `kind`,
    /// among those `isWanted` keeps, in that order.
    public func first(_ limit: Int, of kind: BrewPackageKind, where isWanted: (String) -> Bool) -> [String] {
        Array(byName.names(kind).filter(isWanted).prefix(limit))
            + Array(describedOnly(kind).filter(isWanted).prefix(limit))
    }
}

/// Homebrew's anonymous analytics (`brew analytics`). Homebrew's own setting: it also applies
/// to brew in Terminal.
public enum BrewAnalytics: Sendable, Equatable {
    case on
    case off
    /// `HOMEBREW_NO_ANALYTICS` is set (for example in a brew.env file): brew keeps analytics
    /// off whatever `brew analytics on` records.
    case keptOffByVariable
}
