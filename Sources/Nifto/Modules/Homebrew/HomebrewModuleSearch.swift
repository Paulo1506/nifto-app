// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// What a search finds, apart from the module's state: the module stores the result.
extension HomebrewModule {
    static let searchDetailLimit = 25

    /// The names brew finds, sorted into installed packages (already in the list) and the
    /// others, whose details are fetched: `limit` per search brew ran and per kind, the list is
    /// a preview, refined by typing or Show More. `matches`: names found earlier for this
    /// query, to fetch more details without searching brew again.
    func findPackages(
        for query: String, limit: Int, reusing matches: BrewSearchMatches?
    ) async throws -> SearchResults {
        let matches = if let matches { matches } else { try await client.search(query) }
        var found: [BrewPackage] = []
        var installedFound: [BrewPackage] = []
        for kind in BrewPackageKind.allCases {
            installedFound += matches.all(kind).compactMap { installedPackage(named: $0, kind: kind) }
            let missing = matches.first(limit, of: kind, where: notInstalled(kind: kind))
            found += try await details(of: missing, kind: kind)
        }
        return SearchResults(
            query: query, matches: matches, limit: limit, packages: found.uniqued(),
            installedFound: installedFound.uniqued())
    }

    /// How much of the search for `query` the list shows, or `nil` when it shows all
    /// of it (or no search for them is on screen). Counts the names brew found, a tap's formula
    /// once; an alias and its formula count twice, and show as one row.
    func moreResults(query: String) -> MoreResults? {
        guard let results = shownResults(for: query) else { return nil }
        var shown = 0
        var found = 0
        for kind in BrewPackageKind.allCases {
            shown += results.matches.first(results.limit, of: kind, where: notInstalled(kind: kind)).count
            found += results.matches.count(of: kind, where: notInstalled(kind: kind))
        }
        return shown < found ? MoreResults(shown: shown, found: found) : nil
    }

    /// The results on screen when they answer `query` as typed (spaces around it do not
    /// count), or `nil` when they answer another search.
    func shownResults(for query: String) -> SearchResults? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return searchResults?.query == trimmed ? searchResults : nil
    }

    /// Whether a name brew found for `kind` is not installed: the results show only those,
    /// installed ones are already in the list above them.
    private func notInstalled(kind: BrewPackageKind) -> (String) -> Bool {
        { !self.isInstalled($0, kind: kind) }
    }

    /// Details of packages that are not installed. A name brew cannot describe (e.g. from a
    /// tap it refuses to load) still shows, with its name only.
    private func details(of names: [String], kind: BrewPackageKind) async throws -> [BrewPackage] {
        do {
            return try await client.packages(named: names, kind: kind)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return names.map {
                BrewPackage(
                    kind: kind, name: $0, displayName: $0, summary: nil, installedVersion: "?",
                    latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
            }
        }
    }
}

extension [BrewPackage] {
    /// Each package once. The name search can find an alias and the description search its
    /// formula (`7zip`, `sevenzip`): `brew info` gives both the same full name. (brew drops the
    /// alias itself only when its own search found the formula too.)
    fileprivate func uniqued() -> Self {
        var seen: Set<BrewPackage.ID> = []
        return filter { seen.insert($0.id).inserted }
    }
}
