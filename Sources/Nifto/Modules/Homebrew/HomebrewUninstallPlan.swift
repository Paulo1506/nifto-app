// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// What uninstalling a selection would do, worked out before asking the user: the size of
/// each package, and which of them other installed packages still need.
struct UninstallPlan: Identifiable {
    struct Item: Identifiable {
        let package: BrewPackage
        /// Bytes on disk, `nil` if it could not be measured.
        let size: Int64?
        var id: String { package.id }
    }

    let id = UUID()
    let items: [Item]
    /// For each selected package that others need: the names of those others.
    /// Packages that are part of the selection do not count: they go too.
    let dependents: [BrewPackage.ID: [String]]

    init(items: [Item], dependents: [BrewPackage.ID: [String]]) {
        self.items = items
        let selected = Set(items.flatMap { [$0.package.name, $0.package.displayName] })
        self.dependents = dependents.compactMapValues { names in
            let others = names.filter { !selected.contains($0) }
            return others.isEmpty ? nil : others
        }
    }

    /// Selected packages that others still need: removing them could break those.
    var needed: [Item] { items.filter { dependents[$0.id] != nil } }
    /// Selected packages nothing else needs.
    var safe: [Item] { items.filter { dependents[$0.id] == nil } }

    /// Selected packages that are pinned: brew refuses to uninstall them, so they are unpinned
    /// first, and the confirmation says so.
    var pinned: [Item] { items.filter(\.package.isPinned) }

    /// Total size, when every package could be measured.
    var totalSize: Int64? {
        items.reduce(Int64(0)) { total, item in
            guard let total, let size = item.size else { return nil }
            return total + size
        }
    }
}
