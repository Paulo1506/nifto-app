// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

struct HomebrewRow: Identifiable, Hashable {
    /// Sorted in this order: what needs attention first.
    enum State: Int, Comparable {
        case updateAvailable, installed, dependency, notInstalled

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let package: BrewPackage
    let state: State
    let version: String
    let newVersion: String?
    let skippedVersion: String?
    var service: BrewService?

    var id: BrewPackage.ID { package.id }
    var isInstalled: Bool { state != .notInstalled }

    var versionText: String { newVersion.map { "\(version) → \($0)" } ?? version }
}

extension BrewPackageKind {
    var label: LocalizedStringResource {
        switch self {
        case .formula: "Formula"
        case .cask: "Cask"
        }
    }
}

/// In the order of the filter's segments.
enum HomebrewFilter: Hashable, CaseIterable {
    case all
    case updates
    case services
}

enum HomebrewItem: Hashable {
    case overview
    case sources
    case package(HomebrewRow.ID)

    /// An empty selection goes back to the Homebrew line, so the details are never blank.
    static func kept(_ selection: Set<Self>, shown: some Sequence<HomebrewRow.ID>) -> Set<Self> {
        let shownIDs = Set(shown)
        let kept = selection.filter {
            guard case .package(let id) = $0 else { return true }
            return shownIDs.contains(id)
        }
        return kept.isEmpty ? [.overview] : kept
    }

    static func lineAbove(_ selection: Set<Self>, firstShown: HomebrewRow.ID?) -> Self? {
        if selection == [.sources] { return .overview }
        guard let firstShown, selection == [.package(firstShown)] else { return nil }
        return .sources
    }

    static func lineBelow(_ selection: Set<Self>, firstShown: HomebrewRow.ID?) -> Self? {
        if selection == [.overview] { return .sources }
        guard selection == [.sources], let firstShown else { return nil }
        return .package(firstShown)
    }
}

extension Set<HomebrewItem> {
    var packageIDs: Set<HomebrewRow.ID> {
        Set<HomebrewRow.ID>(
            compactMap {
                guard case .package(let id) = $0 else { return nil }
                return id
            })
    }
}

enum HomebrewDetail: Equatable {
    case overview
    case sources
    case package(HomebrewRow)
    case packages([HomebrewRow])
}

extension HomebrewModule {
    func rows(
        query: String, filter: HomebrewFilter, keeping: Set<HomebrewRow.ID> = []
    ) -> [HomebrewRow] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let versions = updateVersions
        let results = shownResults(for: trimmed)

        let foundIDs = results?.foundIDs ?? []
        var rows = installed.filter { $0.matches(trimmed) || foundIDs.contains($0.id) }
            .map { installedRow($0, versions: versions) }
        if !trimmed.isEmpty, let results {
            rows += results.toInstall(excluding: Set(rows.map(\.id)), isInstalled: isInstalled).map(searchRow)
        }
        switch filter {
        case .all: break
        case .updates: rows = rows.filter { $0.state == .updateAvailable || keeping.contains($0.id) }
        case .services: rows = rows.filter { $0.service != nil }
        }
        return rows.sorted(by: HomebrewRow.listOrder)
    }
}

extension Collection<HomebrewRow> {
    var toPin: [HomebrewRow] { filter { $0.isInstalled && !$0.package.isPinned } }
    var toUnpin: [HomebrewRow] { filter { $0.isInstalled && $0.package.isPinned } }
}

extension HomebrewRow {
    static func listOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.state != rhs.state { return lhs.state < rhs.state }
        return lhs.package.displayName.localizedStandardCompare(rhs.package.displayName) == .orderedAscending
    }
}

extension HomebrewModule {
    func detail(for selection: Set<HomebrewItem>) -> HomebrewDetail {
        let rows = selection.packageIDs.compactMap(row(id:)).sorted(by: HomebrewRow.listOrder)
        switch rows.count {
        case 0: return selection.contains(.sources) ? .sources : .overview
        case 1: return .package(rows[0])
        default: return .packages(rows)
        }
    }

    /// Whatever the query and the filter: the details follow the selection, even to a package the list does not show (a
    /// dependency clicked in them).
    func row(id: HomebrewRow.ID) -> HomebrewRow? {
        if let package = installed.first(where: { $0.id == id }) {
            return installedRow(package, versions: updateVersions)
        }
        return searchResults?.toInstall(excluding: [], isInstalled: isInstalled).first { $0.id == id }.map(searchRow)
    }

    func listShowing(
        _ ids: Set<HomebrewRow.ID>, query: String, filter: HomebrewFilter,
        keeping: Set<HomebrewRow.ID> = []
    ) -> (query: String, filter: HomebrewFilter)? {
        let shown = rows(query: query, filter: filter, keeping: keeping).map(\.id)
        guard !ids.isSubset(of: shown) else { return nil }
        let matching = rows(query: query, filter: .all).map(\.id)
        return (ids.isSubset(of: matching) ? query : "", .all)
    }

    /// Like Mail's Unread mailbox, a line does not vanish under the user while it is selected; an uninstalled package
    /// still leaves.
    func keptInView(_ selected: Set<HomebrewRow.ID>, shown: Set<HomebrewRow.ID>) -> Set<HomebrewRow.ID> {
        selected.subtracting(shown).filter { id in installed.contains { $0.id == id } }
    }

    /// brew skips the pinned ones: their version is the one a pin holds back, not an update (Homebrew 7.0.21).
    private var updateVersions: [BrewPackage.ID: String] {
        Dictionary(outdated.map { ($0.id, $0.currentVersion) }, uniquingKeysWith: { first, _ in first })
    }

    private func installedRow(_ package: BrewPackage, versions: [BrewPackage.ID: String]) -> HomebrewRow {
        let newer = versions[package.id]
        let newVersion = package.isPinned ? nil : newer
        let state: HomebrewRow.State =
            newVersion != nil ? .updateAvailable : package.installedOnRequest ? .installed : .dependency
        return HomebrewRow(
            package: package, state: state, version: package.shownVersion, newVersion: newVersion,
            skippedVersion: package.isPinned ? newer : nil, service: services.service(for: package))
    }

    private func searchRow(_ package: BrewPackage) -> HomebrewRow {
        HomebrewRow(
            package: package, state: .notInstalled, version: package.latestVersion ?? "", newVersion: nil,
            skippedVersion: nil)
    }
}

extension HomebrewModule.SearchResults {
    fileprivate func toInstall(
        excluding shown: Set<BrewPackage.ID>, isInstalled: (String, BrewPackageKind) -> Bool
    ) -> [BrewPackage] {
        var seen = shown
        return (packages + installedFound.map(\.uninstalled))
            .filter { seen.insert($0.id).inserted && !isInstalled($0.name, $0.kind) }
    }
}

extension BrewPackage {
    fileprivate var uninstalled: BrewPackage {
        BrewPackage(
            kind: kind, name: name, displayName: displayName, summary: summary, installedVersion: "",
            latestVersion: latestVersion, isPinned: false, installedOnRequest: false,
            homepage: homepage, appPaths: appPaths, details: details)
    }

    fileprivate func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(query) || displayName.localizedCaseInsensitiveContains(query)
            || (summary?.localizedCaseInsensitiveContains(query) ?? false)
    }
}
