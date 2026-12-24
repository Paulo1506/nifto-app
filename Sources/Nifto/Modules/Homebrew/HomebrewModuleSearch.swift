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
    ///
    /// brew prints nothing at all when it refuses one of the names: the others are asked for again without it. When
    /// `isRefused` finds it among none of them (e.g. a renamed package: brew gives its new name), each half is asked
    /// for alone.
    private func details(of names: [String], kind: BrewPackageKind) async throws -> [BrewPackage] {
        do {
            return try await client.packages(named: names, kind: kind)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard let refused = Self.refusedPackage(in: error) else { return names.map { .nameOnly($0, kind: kind) } }
            let leftOut = names.filter { isRefused($0, with: refused) }
            if !leftOut.isEmpty {
                let left = names.filter { !leftOut.contains($0) }
                return try await details(of: left, kind: kind) + leftOut.map { .nameOnly($0, kind: kind) }
            }
            guard names.count > 1 else { return names.map { .nameOnly($0, kind: kind) } }
            let middle = names.count / 2
            async let first = details(of: Array(names[..<middle]), kind: kind)
            async let second = details(of: Array(names[middle...]), kind: kind)
            return try await first + second
        }
    }

    /// The package brew refused to load, `nil` when the error is about something else.
    private static func refusedPackage(in error: any Error) -> BrewTrustTarget? {
        guard case BrewError.commandFailed(_, let errorOutput, _) = error else { return nil }
        return BrewParser.errorReason(from: errorOutput).flatMap(BrewTrustTarget.init(refusal:))
    }

    /// Whether `name` comes from the source brew just refused a package of, and the trust list does not name it:
    /// brew would refuse such packages one after the other. While the list is not read, all of that source count.
    private func isRefused(_ name: String, with refused: BrewTrustTarget) -> Bool {
        guard let target = BrewTrustTarget(kind: refused.kind, name: name),
            target.tapName.lowercased() == refused.tapName.lowercased()
        else { return false }
        return taps.sources?.lists(target) != true
    }
}

extension BrewPackage {
    /// A package brew gives no details of.
    fileprivate static func nameOnly(_ name: String, kind: BrewPackageKind) -> Self {
        Self(
            kind: kind, name: name, displayName: name, summary: nil, installedVersion: "?",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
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
