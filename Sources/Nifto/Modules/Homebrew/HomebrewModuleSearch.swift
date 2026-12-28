// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension HomebrewModule {
    static let searchDetailLimit = 25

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

    /// Counts the names brew found, a tap's formula once; an alias and its formula count twice, and show as one row.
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

    func shownResults(for query: String) -> SearchResults? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return searchResults?.query == trimmed ? searchResults : nil
    }

    private func notInstalled(kind: BrewPackageKind) -> (String) -> Bool {
        { !self.isInstalled($0, kind: kind) }
    }

    /// brew prints nothing at all when it refuses one of the names (Homebrew 7.0.21): the others are asked for again
    /// without it. When `isRefused` finds it among none of them (e.g. a renamed package: brew gives its new name), each
    /// half is asked for alone.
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
    fileprivate static func nameOnly(_ name: String, kind: BrewPackageKind) -> Self {
        Self(
            kind: kind, name: name, displayName: name, summary: nil, installedVersion: "?",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
    }
}

extension [BrewPackage] {
    /// Each package once. The name search can find an alias and the description search its formula (`7zip`,
    /// `sevenzip`): `brew info` gives both the same full name (Homebrew 7.0.21). (brew drops the alias itself only when
    /// its own search found the formula too.)
    fileprivate func uniqued() -> Self {
        var seen: Set<BrewPackage.ID> = []
        return filter { seen.insert($0.id).inserted }
    }
}
