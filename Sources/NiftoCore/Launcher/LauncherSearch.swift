// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct LauncherItem: Sendable {
    let id: String
    let title: String
    let otherNames: [String]
    let aliases: [String]

    public init(id: String, title: String, otherNames: [String] = [], aliases: [String] = []) {
        self.id = id
        self.title = title
        self.otherNames = otherNames
        self.aliases = aliases
    }
}

/// The names of a list, prepared once: too slow to do again at each letter typed.
public struct LauncherSearch: Sendable {
    private struct PreparedItem: Sendable {
        let id: String
        let names: [SearchText]
        let aliases: [SearchText]
    }

    private struct Match {
        let id: String
        let quality: MatchQuality
        let count: Int
        let isRunning: Bool
    }

    private let itemsByName: [PreparedItem]

    public init(_ items: [LauncherItem]) {
        let sorted = items.sorted {
            switch $0.title.localizedStandardCompare($1.title) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.id < $1.id
            }
        }
        itemsByName = sorted.map { item in
            PreparedItem(
                id: item.id,
                names: ([item.title] + item.otherNames).map(SearchText.init),
                aliases: item.aliases.map(SearchText.init))
        }
    }

    public func ids(matching text: String, counts: [String: Int], running: Set<String>) -> [String] {
        guard let typed = TypedText(text) else { return [] }
        let matches = itemsByName.compactMap { item -> Match? in
            guard let quality = typed.quality(names: item.names, aliases: item.aliases) else { return nil }
            return Match(
                id: item.id, quality: quality,
                count: counts[item.id, default: 0], isRunning: running.contains(item.id))
        }
        return matches.sorted(by: Self.isShownBefore).map(\.id)
    }

    private static func isShownBefore(_ first: Match, _ second: Match) -> Bool {
        if first.quality.group != second.quality.group { return first.quality.group < second.quality.group }
        if first.count != second.count { return first.count > second.count }
        if first.isRunning != second.isRunning { return first.isRunning }
        return first.quality.rawValue < second.quality.rawValue
    }
}

extension MatchQuality {
    /// Inside a group, what is chosen most comes before a better match.
    fileprivate var group: Int {
        switch self {
        case .exactAlias: 0
        case .exactName: 1
        case .startOfName, .startsOfWords, .initials: 2
        case .contains: 3
        }
    }
}
