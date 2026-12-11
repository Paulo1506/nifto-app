// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// What the views ask the module, worked out from its state.
extension HomebrewModule {
    /// Outdated packages `brew upgrade` will upgrade: pinned ones are skipped.
    var upgradable: [BrewOutdatedPackage] { outdated.filter { !$0.isPinned } }

    func isInstalled(_ name: String, kind: BrewPackageKind) -> Bool {
        installed.contains { $0.kind == kind && ($0.name == name || $0.displayName == name) }
    }

    /// Not while a variable keeps analytics off: brew would record the choice and send nothing.
    var canChangeAnalytics: Bool {
        guard case .loaded(let current) = analytics, current != .keptOffByVariable else { return false }
        return !session.isRunning
    }
}
