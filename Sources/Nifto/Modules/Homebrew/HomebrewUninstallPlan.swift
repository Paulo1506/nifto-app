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

    /// The brew commands that uninstall the confirmed packages. `includingNeeded`: also the
    /// ones others need ("Uninstall All"); otherwise only the safe ones.
    func writes(includingNeeded: Bool) throws -> [BrewWrite] {
        let confirmed = includingNeeded ? items : safe
        // brew refuses a pinned package ("You must unpin it to uninstall") and still exits
        // with 0, so it would look done: unpin first, as the confirmation said.
        let toUnpin = confirmed.filter(\.package.isPinned).map(\.package.ref)
        let unpin = try toUnpin.byKind().map { try BrewWrite.unpin($0.names, kind: $0.kind) }
        // Only what the user saw at risk is forced: `--ignore-dependencies` turns brew's check
        // off for every package of the command, including one whose check failed.
        let forcedIDs = includingNeeded ? Set(needed.map(\.id)) : []
        let forced = confirmed.filter { forcedIDs.contains($0.id) }.map(\.package.ref)
        let others = confirmed.filter { !forcedIDs.contains($0.id) }.map(\.package.ref)
        // brew counts as a dependent any package still installed, even one a later command of
        // this list removes: casks first (a formula never needs a cask, a cask may need a
        // formula), then the forced formulae, which the remaining ones may need.
        let casks = try others.byKind([.cask]).map { try BrewWrite.uninstall($0.names, kind: $0.kind) }
        let force = try forced.byKind().map {
            try BrewWrite.uninstall($0.names, kind: $0.kind, ignoringDependencies: true)
        }
        let formulae = try others.byKind([.formula]).map { try BrewWrite.uninstall($0.names, kind: $0.kind) }
        return unpin + casks + force + formulae
    }

    /// Total size, when every package could be measured.
    var totalSize: Int64? {
        items.reduce(Int64(0)) { total, item in
            guard let total, let size = item.size else { return nil }
            return total + size
        }
    }
}
