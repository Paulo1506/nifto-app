// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// A line of the package list: an installed package, or one a search found.
struct HomebrewRow: Identifiable, Hashable {
    /// Sorted in this order: what needs attention first.
    enum State: Int, Comparable {
        case updateAvailable, installed, dependency, notInstalled

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let package: BrewPackage
    let state: State
    /// Version shown: the installed one, or the one a search would install.
    let version: String
    /// The newer version, for a package with an update.
    let newVersion: String?
    /// The newer version brew skips because the package is pinned.
    let skippedVersion: String?

    var id: BrewPackage.ID { package.id }
    var isInstalled: Bool { state != .notInstalled }

    /// "1.24", or "1.24 → 1.25" when an update is available.
    var versionText: String { newVersion.map { "\(version) → \($0)" } ?? version }

    var kindName: LocalizedStringResource { package.kind == .formula ? "Formula" : "Cask" }
}

/// Which packages the list shows.
enum HomebrewFilter: Hashable {
    case all
    case updates
}

/// A line of the list that can be selected: the Homebrew line at the top, or a package.
enum HomebrewItem: Hashable {
    case overview
    case package(HomebrewRow.ID)

    /// What stays selected once the list shows `shown`: a package that left it (uninstalled,
    /// filtered out) leaves the selection, and an empty selection goes back to the Homebrew
    /// line, so the details are never blank.
    static func kept(_ selection: Set<Self>, shown: some Sequence<HomebrewRow.ID>) -> Set<Self> {
        let shownIDs = Set(shown)
        let kept = selection.filter {
            guard case .package(let id) = $0 else { return true }
            return shownIDs.contains(id)
        }
        return kept.isEmpty ? [.overview] : kept
    }
}

extension Set<HomebrewItem> {
    /// The packages among the selected lines.
    var packageIDs: Set<HomebrewRow.ID> {
        Set<HomebrewRow.ID>(
            compactMap {
                guard case .package(let id) = $0 else { return nil }
                return id
            })
    }
}

/// What the details column shows for a selection.
enum HomebrewDetail: Equatable {
    /// The Homebrew line, or no package found: Homebrew's state, maintenance and health.
    case overview
    case package(HomebrewRow)
    /// Several packages, sorted as in the list: what can be done to all of them.
    case packages([HomebrewRow])
}

extension HomebrewModule {
    /// The package list for a query and a filter. Installed packages are filtered by the
    /// query; packages found by a search for that same query follow, not installed.
    /// Sorted by state (updates first), then by name. `keeping`: rows the Updates filter
    /// shows even when they are no longer updates (`keptInView`).
    func rows(query: String, filter: HomebrewFilter, keeping: Set<HomebrewRow.ID> = []) -> [HomebrewRow] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let versions = updateVersions

        var rows = installed.filter { $0.matches(trimmed) }.map { installedRow($0, versions: versions) }
        if !trimmed.isEmpty, let results = searchResults, results.query == trimmed {
            let installedIDs = Set(rows.map(\.id))
            rows += results.packages.filter { !installedIDs.contains($0.id) && !isInstalled($0.name, kind: $0.kind) }
                .map(searchRow)
        }
        if filter == .updates {
            rows = rows.filter { $0.state == .updateAvailable || keeping.contains($0.id) }
        }
        return rows.sorted(by: HomebrewRow.listOrder)
    }
}

extension Collection<HomebrewRow> {
    /// The installed packages Pin applies to: those not pinned yet.
    var toPin: [HomebrewRow] { filter { $0.isInstalled && !$0.package.isPinned } }
    /// The packages Unpin applies to.
    var toUnpin: [HomebrewRow] { filter { $0.isInstalled && $0.package.isPinned } }
}

extension HomebrewRow {
    /// By state (updates first), then by name.
    static func listOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.state != rhs.state { return lhs.state < rhs.state }
        return lhs.package.displayName.localizedStandardCompare(rhs.package.displayName) == .orderedAscending
    }
}

extension HomebrewModule {
    /// The details for a selection. A package counts even when the list does not show it (a
    /// dependency followed from the details); the Homebrew line counts only when no package is
    /// selected with it.
    func detail(for selection: Set<HomebrewItem>) -> HomebrewDetail {
        let rows = selection.packageIDs.compactMap(row(id:)).sorted(by: HomebrewRow.listOrder)
        switch rows.count {
        case 0: return .overview
        case 1: return .package(rows[0])
        default: return .packages(rows)
        }
    }

    /// The row of a selected package, whatever the query and the filter: the details follow
    /// the selection, even to a package the list does not show (a dependency clicked in them).
    func row(id: HomebrewRow.ID) -> HomebrewRow? {
        if let package = installed.first(where: { $0.id == id }) {
            return installedRow(package, versions: updateVersions)
        }
        return searchResults?.packages.first { $0.id == id }.map(searchRow)
    }

    /// How the list must change so every selected package shows in it (one picked in the
    /// details may be hidden by the search or the filter), or `nil` when they all show.
    /// The search is cleared only when it hides one.
    func listShowing(
        _ ids: Set<HomebrewRow.ID>, query: String, filter: HomebrewFilter, keeping: Set<HomebrewRow.ID> = []
    ) -> (query: String, filter: HomebrewFilter)? {
        guard !ids.isSubset(of: rows(query: query, filter: filter, keeping: keeping).map(\.id)) else { return nil }
        let matching = rows(query: query, filter: .all).map(\.id)
        return (ids.isSubset(of: matching) ? query : "", .all)
    }

    /// The selected packages a list filtered by Updates must keep showing: those it no longer
    /// shows (pinned or upgraded meanwhile) but that are still installed. Like Mail's Unread
    /// mailbox, a line does not vanish under the user while it is selected; an uninstalled
    /// package still leaves.
    func keptInView(_ selected: Set<HomebrewRow.ID>, shown: Set<HomebrewRow.ID>) -> Set<HomebrewRow.ID> {
        selected.subtracting(shown).filter { id in installed.contains { $0.id == id } }
    }

    /// The newer version of each outdated package, read once per list. brew skips the pinned
    /// ones: their version is the one a pin holds back, not an update.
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
            skippedVersion: package.isPinned ? newer : nil)
    }

    private func searchRow(_ package: BrewPackage) -> HomebrewRow {
        HomebrewRow(
            package: package, state: .notInstalled, version: package.latestVersion ?? "", newVersion: nil,
            skippedVersion: nil)
    }
}

extension BrewPackage {
    fileprivate func matches(_ query: String) -> Bool {
        query.isEmpty
            || name.localizedCaseInsensitiveContains(query)
            || displayName.localizedCaseInsensitiveContains(query)
            || (summary?.localizedCaseInsensitiveContains(query) ?? false)
    }
}
