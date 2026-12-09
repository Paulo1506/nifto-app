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

    var id: BrewPackage.ID { package.id }
    var isInstalled: Bool { state != .notInstalled }
}

/// Which packages the list shows.
enum HomebrewFilter: Hashable {
    case all
    case updates
}

extension HomebrewModule {
    /// The package list for a query and a filter. Installed packages are filtered by the
    /// query; packages found by a search for that same query follow, not installed.
    /// Sorted by state (updates first), then by name.
    func rows(query: String, filter: HomebrewFilter) -> [HomebrewRow] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let newVersions = Dictionary(
            upgradable.map { ($0.id, $0.currentVersion) }, uniquingKeysWith: { first, _ in first })

        var rows = installed.filter { $0.matches(trimmed) }.map { package in
            let newVersion = newVersions[package.id]
            let state: HomebrewRow.State =
                newVersion != nil ? .updateAvailable : package.installedOnRequest ? .installed : .dependency
            return HomebrewRow(
                package: package, state: state, version: package.installedVersion, newVersion: newVersion)
        }
        if !trimmed.isEmpty, let results = searchResults, results.query == trimmed {
            let installedIDs = Set(rows.map(\.id))
            rows += results.packages.filter { !installedIDs.contains($0.id) && !isInstalled($0.name, kind: $0.kind) }
                .map {
                    HomebrewRow(package: $0, state: .notInstalled, version: $0.latestVersion ?? "", newVersion: nil)
                }
        }
        if filter == .updates {
            rows = rows.filter { $0.state == .updateAvailable }
        }
        return rows.sorted {
            if $0.state != $1.state { return $0.state < $1.state }
            return $0.package.displayName.localizedStandardCompare($1.package.displayName) == .orderedAscending
        }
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
