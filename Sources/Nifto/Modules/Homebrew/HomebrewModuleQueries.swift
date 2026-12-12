// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// What the views ask the module, worked out from its state.
extension HomebrewModule {
    /// Outdated packages `brew upgrade` will upgrade: pinned ones are skipped.
    var upgradable: [BrewOutdatedPackage] { outdated.filter { !$0.isPinned } }

    /// Something to clean up, with or without every downloaded file: "Clean Up…" opens the
    /// confirmation, where the user picks.
    var hasCleanupWork: Bool {
        let files = [cleanupPreview, fullCleanupPreview].contains { $0.map(CleanupChoice.hasWork) == true }
        return files || !(autoremovePreview ?? []).isEmpty
    }

    var statusBadge: String? {
        upgradable.isEmpty ? nil : String(inflecting: "^[\(upgradable.count) update](inflect: true) available")
    }

    var sidebarBadge: Int { upgradable.count }

    func isInstalled(_ name: String, kind: BrewPackageKind) -> Bool {
        installedPackage(named: name, kind: kind) != nil
    }

    /// The installed package a name from brew stands for: its full name, or the name it is
    /// shown with (a formula's short name, a cask's app name).
    func installedPackage(named name: String, kind: BrewPackageKind) -> BrewPackage? {
        installed.first { $0.kind == kind && ($0.name == name || $0.displayName == name) }
    }

    /// Not while a variable keeps analytics off: brew would record the choice and send nothing.
    var canChangeAnalytics: Bool {
        guard case .loaded(let current) = analytics, current != .keptOffByVariable else { return false }
        return !session.isRunning
    }

    /// Disk space the package takes, measured off the main thread: it walks every file.
    /// `nil` when nothing was found where Homebrew keeps it: better no figure than "Zero KB".
    /// Cancelling the caller (the details moving to another package) stops the measure.
    @concurrent
    nonisolated func diskUsage(of package: BrewPackage) async -> Int64? {
        let bytes = client.diskUsage(of: package)
        return bytes > 0 ? bytes : nil
    }
}
