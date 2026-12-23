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
    /// The formula's background service, if it has one.
    var service: BrewService?

    var id: BrewPackage.ID { package.id }
    var isInstalled: Bool { state != .notInstalled }

    /// "1.24", or "1.24 → 1.25" when an update is available.
    var versionText: String { newVersion.map { "\(version) → \($0)" } ?? version }
}

extension BrewPackageKind {
    /// "Formula" or "Cask", as the list, the details and the confirmations show it.
    var label: LocalizedStringResource {
        switch self {
        case .formula: "Formula"
        case .cask: "Cask"
        }
    }
}

/// Which packages the list shows, in the order of the filter's segments.
enum HomebrewFilter: Hashable, CaseIterable {
    case all
    case updates
    /// The formulae that have a service, each with the service's state.
    case services
}

/// A line that can be selected: one of the two fixed above the list (Homebrew, then its sources),
/// or a package.
enum HomebrewItem: Hashable {
    case overview
    case sources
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

    /// The line ↑ selects where the list does not move by itself: the Sources line from the first
    /// package, the Homebrew line from the Sources line. `nil` anywhere else.
    static func lineAbove(_ selection: Set<Self>, firstShown: HomebrewRow.ID?) -> Self? {
        if selection == [.sources] { return .overview }
        guard let firstShown, selection == [.package(firstShown)] else { return nil }
        return .sources
    }

    /// The line ↓ selects from a fixed line: the Sources line from the Homebrew line, then the
    /// first package, if the list shows one. `nil` anywhere else.
    static func lineBelow(_ selection: Set<Self>, firstShown: HomebrewRow.ID?) -> Self? {
        if selection == [.overview] { return .sources }
        guard selection == [.sources], let firstShown else { return nil }
        return .package(firstShown)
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
    /// The Sources line: where Homebrew finds packages.
    case sources
    case package(HomebrewRow)
    /// Several packages, sorted as in the list: what can be done to all of them.
    case packages([HomebrewRow])
}

extension HomebrewModule {
    /// The package list for a query and a filter: the installed packages the query matches,
    /// plus any package brew found, even one installed from the results since; then the
    /// packages that search found and that are not installed. Sorted by state (updates first),
    /// then by name. `keeping`: rows the Updates filter shows even when they
    /// are no longer updates (`keptInView`).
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
    /// dependency followed from the details); the Homebrew and Sources lines count only when no
    /// package is selected with them.
    func detail(for selection: Set<HomebrewItem>) -> HomebrewDetail {
        let rows = selection.packageIDs.compactMap(row(id:)).sorted(by: HomebrewRow.listOrder)
        switch rows.count {
        case 0: return selection.contains(.sources) ? .sources : .overview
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
        return searchResults?.toInstall(excluding: [], isInstalled: isInstalled).first { $0.id == id }.map(searchRow)
    }

    /// How the list must change so every selected package shows in it (one picked in the
    /// details may be hidden by the search or the filter), or `nil` when they all show.
    /// The search is cleared only when it hides one.
    func listShowing(
        _ ids: Set<HomebrewRow.ID>, query: String, filter: HomebrewFilter,
        keeping: Set<HomebrewRow.ID> = []
    ) -> (query: String, filter: HomebrewFilter)? {
        let shown = rows(query: query, filter: filter, keeping: keeping).map(\.id)
        guard !ids.isSubset(of: shown) else { return nil }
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
            skippedVersion: package.isPinned ? newer : nil, service: services.service(for: package))
    }

    private func searchRow(_ package: BrewPackage) -> HomebrewRow {
        HomebrewRow(
            package: package, state: .notInstalled, version: package.latestVersion ?? "", newVersion: nil,
            skippedVersion: nil)
    }
}

extension HomebrewModule.SearchResults {
    /// The packages found that are not installed now: those that were not when brew searched,
    /// then those uninstalled since. Each once.
    fileprivate func toInstall(
        excluding shown: Set<BrewPackage.ID>, isInstalled: (String, BrewPackageKind) -> Bool
    ) -> [BrewPackage] {
        var seen = shown
        return (packages + installedFound.map(\.uninstalled))
            .filter { seen.insert($0.id).inserted && !isInstalled($0.name, $0.kind) }
    }
}

extension BrewPackage {
    /// The package as it is once uninstalled outside a search: no installed version, no pin
    /// (the row would still show the pin icon). Its other details still describe it.
    fileprivate var uninstalled: BrewPackage {
        BrewPackage(
            kind: kind, name: name, displayName: displayName, summary: summary, installedVersion: "",
            latestVersion: latestVersion, isPinned: false, installedOnRequest: false,
            homepage: homepage, appPaths: appPaths, details: details)
    }

    /// Whether the query is in what brew's searches look at, on the spot while brew searches:
    /// the names (and a cask's app name) and the description. brew's answer then adds what this
    /// misses.
    fileprivate func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(query) || displayName.localizedCaseInsensitiveContains(query)
            || (summary?.localizedCaseInsensitiveContains(query) ?? false)
    }
}
