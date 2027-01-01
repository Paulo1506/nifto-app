// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Keeps no copy of the counts: one kept by a second reader would write erased counts back.
public struct ChoiceCounts {
    private static let key = "launcher.counts"
    private static let halvingCount = 100

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var byID: [String: Int] {
        let entries = defaults.dictionary(forKey: Self.key) ?? [:]
        return entries.compactMapValues { entry in
            guard let count = entry as? Int, (1..<Self.halvingCount).contains(count) else { return nil }
            return count
        }
    }

    public var mostChosenIDs: [String] {
        byID.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    public func add(_ result: LauncherResult) {
        guard let id = result.countedID else { return }
        var counts = byID
        counts[id, default: 0] += 1
        if counts[id] == Self.halvingCount {
            counts = counts.mapValues { $0 / 2 }.filter { $0.value > 0 }
        }
        defaults.set(counts, forKey: Self.key)
    }

    public func eraseAll() {
        defaults.removeObject(forKey: Self.key)
    }
}
