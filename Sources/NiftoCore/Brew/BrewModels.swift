// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewPackageKind: String, Sendable, Hashable, CaseIterable {
    case formula
    case cask

    public var flag: String {
        switch self {
        case .formula: "--formula"
        case .cask: "--cask"
        }
    }
}

public struct BrewPackageRef: Sendable, Hashable {
    public let name: String
    public let kind: BrewPackageKind

    public init(name: String, kind: BrewPackageKind) {
        self.name = name
        self.kind = kind
    }

    public static func shortName(_ name: String) -> String {
        name.split(separator: "/").last.map(String.init) ?? name
    }
}

extension Sequence<BrewPackageRef> {
    public func byKind(
        _ order: [BrewPackageKind] = BrewPackageKind.allCases
    ) -> [(kind: BrewPackageKind, names: [String])] {
        order.compactMap { kind in
            let names = filter { $0.kind == kind }.map(\.name)
            return names.isEmpty ? nil : (kind, names)
        }
    }
}

public struct BrewPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }
    public var ref: BrewPackageRef { BrewPackageRef(name: name, kind: kind) }

    public let kind: BrewPackageKind
    public let name: String
    public let displayName: String
    public let summary: String?
    public let installedVersion: String
    public let latestVersion: String?
    public let isPinned: Bool
    public let installedOnRequest: Bool
    public let homepage: URL?
    public let appPaths: [String]
    public let details: BrewPackageDetails

    public var shownVersion: String {
        // The app updates itself: brew's record may lag behind (Homebrew 7.0.21).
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
        self.isPinned = isPinned
        self.installedOnRequest = installedOnRequest
        self.homepage = homepage
        self.appPaths = appPaths
        self.details = details
    }
}

public struct BrewPackageDetails: Sendable, Hashable {
    public var license: String?
    public var caveats: String?
    public var dependencies: [String]
    public var installedAt: Date?
    public var updatesItself: Bool
    public var appVersion: String?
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

public struct BrewHiddenPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(ref.kind.rawValue):\(ref.name)" }
    public let ref: BrewPackageRef
    public let reason: String?

    public init(ref: BrewPackageRef, reason: String?) {
        self.ref = ref
        self.reason = reason
    }

    /// Its name is the one brew refuses: `brew list` may still give a renamed formula's former name
    /// (Homebrew 7.0.21).
    public var trustTarget: BrewTrustTarget? {
        reason.flatMap(BrewTrustTarget.init(refusal:))
    }

    public static func missingNames(listed: [String], loaded: [BrewPackage]) -> [String] {
        // A renamed formula's folder may keep its former name.
        let known = Set(loaded.flatMap { [$0.name] + $0.details.formerNames }.map(BrewPackageRef.shortName))
        return listed.filter { !known.contains(BrewPackageRef.shortName($0)) }
    }
}

/// brew writes a dependency with its tap ("user/tap/x") or without it ("x"): the exact name wins
/// (Homebrew 7.0.21).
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

    /// Not enough to uninstall safely: brew also counts the packages that need one through another
    /// (Homebrew 7.0.21).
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

public struct BrewOutdatedPackage: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue):\(name)" }

    public let kind: BrewPackageKind
    public let name: String
    public let currentVersion: String
    public let isPinned: Bool

    public init(
        kind: BrewPackageKind, name: String, currentVersion: String, isPinned: Bool
    ) {
        self.kind = kind
        self.name = name
        self.currentVersion = currentVersion
        self.isPinned = isPinned
    }
}

public struct BrewCleanupItem: Sendable, Hashable {
    public let path: String
    public let size: String?

    public init(path: String, size: String?) {
        self.path = path
        self.size = size
    }

    public var oldVersion: (name: String, version: String)? {
        let parts = path.split(separator: "/").map(String.init)
        guard let index = parts.lastIndex(where: { $0 == "Cellar" || $0 == "Caskroom" }),
            parts.count > index + 2
        else { return nil }
        return (parts[index + 1], parts[index + 2])
    }
}

public struct BrewCleanupPreview: Sendable, Hashable {
    public let items: [BrewCleanupItem]
    public let freedSpace: String?

    public init(items: [BrewCleanupItem], freedSpace: String?) {
        self.items = items
        self.freedSpace = freedSpace
    }

    public var oldVersions: [BrewCleanupItem] { items.filter { $0.oldVersion != nil } }
    public var cachedFiles: [BrewCleanupItem] { items.filter { $0.oldVersion == nil } }
}

public struct BrewSearchResults: Sendable, Hashable {
    public let formulae: [String]
    public let casks: [String]

    public init(formulae: [String], casks: [String]) {
        self.formulae = formulae
        self.casks = casks
    }

    public func names(_ kind: BrewPackageKind) -> [String] {
        switch kind {
        case .formula: formulae
        case .cask: casks
        }
    }
}

/// Kept apart: a common word that matches many names would crowd out what only the descriptions find.
public struct BrewSearchMatches: Sendable, Hashable {
    private let byName: BrewSearchResults
    private let byDescription: BrewSearchResults

    public init(
        byName: BrewSearchResults, byDescription: BrewSearchResults
    ) {
        self.byName = byName
        self.byDescription = byDescription
    }

    public func all(_ kind: BrewPackageKind) -> [String] {
        byName.names(kind) + describedOnly(kind)
    }

    /// The name search writes a tap's formula with its tap, the description search by its short name when it is unique.
    /// Taken for the same package, so a core `foo` found only by its description can be missed for a tap's `foo`.
    private func describedOnly(_ kind: BrewPackageKind) -> [String] {
        let names = byName.names(kind)
        let seen = Set(names).union(names.map(BrewPackageRef.shortName))
        return byDescription.names(kind).filter { !seen.contains($0) }
    }

    public func count(of kind: BrewPackageKind, where isWanted: (String) -> Bool) -> Int {
        all(kind).count(where: isWanted)
    }

    public func first(_ limit: Int, of kind: BrewPackageKind, where isWanted: (String) -> Bool) -> [String] {
        Array(byName.names(kind).filter(isWanted).prefix(limit))
            + Array(describedOnly(kind).filter(isWanted).prefix(limit))
    }
}

public enum BrewAnalytics: Sendable, Equatable {
    case on
    case off
    case keptOffByVariable
}
