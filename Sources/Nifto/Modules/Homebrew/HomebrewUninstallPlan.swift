// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

struct UninstallPlan: Identifiable {
    struct Item: Identifiable {
        let package: BrewPackage
        let size: Int64?
        let service: BrewService?
        var id: String { package.id }

        init(package: BrewPackage, size: Int64?, service: BrewService? = nil) {
            self.package = package
            self.size = size
            self.service = service.flatMap { $0.isLeftBehindByUninstall ? $0 : nil }
        }
    }

    struct Dependent: Hashable {
        let ref: BrewPackageRef
        let displayName: String
    }

    let id = UUID()
    let items: [Item]
    /// Packages that are part of the selection do not count: they go too.
    let dependents: [BrewPackage.ID: [Dependent]]
    /// Selected formulae whose check (`brew uses`) failed, for one kind of package or both: others may
    /// need them. Not forced unless one is known to, so brew's own check still refuses them.
    private let uncheckedIDs: Set<BrewPackage.ID>

    init(items: [Item], dependents: [BrewPackage.ID: [Dependent]], unchecked: Set<BrewPackage.ID> = []) {
        self.items = items
        self.uncheckedIDs = unchecked
        let selected = Set(items.map(\.package.ref))
        self.dependents = dependents.compactMapValues { packages in
            let others = packages.filter { !selected.contains($0.ref) }
            return others.isEmpty ? nil : others
        }
    }

    var needed: [Item] { items.filter { dependents[$0.id] != nil } }
    var safe: [Item] { items.filter { dependents[$0.id] == nil } }
    var unchecked: [Item] { items.filter { uncheckedIDs.contains($0.id) } }
    var checkedSafe: [Item] { safe.filter { !uncheckedIDs.contains($0.id) } }

    /// Whether brew's own check still guards every unchecked package: one known to be needed is
    /// forced by "Uninstall All".
    var brewStillGuardsUnchecked: Bool { unchecked.allSatisfy { dependents[$0.id] == nil } }

    enum SafetyClaim: Equatable {
        case allChecked
        case someChecked
        case noneChecked
    }

    var safetyClaim: SafetyClaim {
        guard !unchecked.isEmpty else { return .allChecked }
        return checkedSafe.isEmpty ? .noneChecked : .someChecked
    }

    var servicesToStop: [Item] { items.filter { $0.service?.canBeStoppedByNifto ?? false } }
    var administratorServices: [Item] { items.filter { $0.service.map { !$0.canBeStoppedByNifto } ?? false } }

    func servicesToStop(includingNeeded: Bool) -> [BrewService] {
        let confirmed = Set((includingNeeded ? items : safe).map(\.id))
        return servicesToStop.filter { confirmed.contains($0.id) }.compactMap(\.service)
    }

    var pinned: [Item] { items.filter(\.package.isPinned) }

    /// `hiddenFormulae`: installed ones brew refuses to load, which go in the same command as the others, so that brew
    /// checks what needs any of them before it removes one.
    func writes(includingNeeded: Bool, hiddenFormulae: [String] = []) throws -> [BrewWrite] {
        let confirmed = includingNeeded ? items : safe
        // brew refuses a pinned package ("You must unpin it to uninstall") and still exits with 0 (`uninstall.rb:67`,
        // Homebrew 7.0.21), so it would look done: unpin first, as the confirmation said.
        let toUnpin = confirmed.filter(\.package.isPinned).map(\.package.ref)
        let unpin = try toUnpin.byKind().map { try BrewWrite.unpin($0.names, kind: $0.kind) }
        // Only what the user saw at risk is forced: `--ignore-dependencies` turns brew's check
        // off for every package of the command, including one whose check failed.
        let forcedIDs = includingNeeded ? Set(needed.map(\.id)) : []
        let forced = confirmed.filter { forcedIDs.contains($0.id) }.map(\.package.ref)
        let others = confirmed.filter { !forcedIDs.contains($0.id) }.map(\.package.ref)
        // brew counts as a dependent any package still installed, even one a later command of this list removes
        // (Homebrew 7.0.21): casks first (a formula never needs a cask, a cask may need a formula), then the forced
        // formulae, which the remaining ones may need.
        let casks = try others.byKind([.cask]).map { try BrewWrite.uninstall($0.names, kind: $0.kind) }
        let force = try forced.byKind().map {
            try BrewWrite.uninstall($0.names, kind: $0.kind, ignoringDependencies: true)
        }
        let hidden = hiddenFormulae.map { BrewPackageRef(name: $0, kind: .formula) }
        let formulae = try (others + hidden).byKind([.formula]).map {
            try BrewWrite.uninstall($0.names, kind: $0.kind)
        }
        return unpin + casks + force + formulae
    }

    func names(_ items: [Item]) -> String {
        ListFormatter.localizedString(byJoining: items.map(\.package.displayName))
    }

    var dependentNames: [String] {
        var seen = Set<String>()
        return needed.flatMap { dependents[$0.id] ?? [] }.map(\.displayName).filter { seen.insert($0).inserted }
    }

    var totalSize: Int64? {
        items.reduce(Int64(0)) { total, item in
            guard let total, let size = item.size else { return nil }
            return total + size
        }
    }
}
