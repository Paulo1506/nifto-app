// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension HomebrewModule {
    var upgradable: [BrewOutdatedPackage] { outdated.filter { !$0.isPinned } }

    var hasCleanupWork: Bool {
        let files = [cleanupPreview, fullCleanupPreview].contains { $0.map(CleanupChoice.hasWork) == true }
        return files || !(autoremovePreview ?? []).isEmpty
    }

    func cleanupChoice(pruneAll: Bool) -> CleanupChoice? {
        cleanupPreview.map {
            CleanupChoice(
                standard: $0, full: fullCleanupPreview, unused: autoremovePreview ?? [], services: services.content,
                pruneAll: pruneAll)
        }
    }

    var hasHiddenFromSources: Bool { hidden.contains { $0.trustTarget != nil } }

    var statusBadge: String? {
        upgradable.isEmpty ? nil : String(inflecting: "^[\(upgradable.count) update](inflect: true) available")
    }

    var sidebarBadge: Int { upgradable.count }

    var servicesInErrorTitle: String {
        String(inflecting: "^[\(services.inError.count) service](inflect: true) in error")
    }

    func installedPackages(upgradedBy packages: [BrewPackageRef]) -> [BrewPackage] {
        let refs = packages.isEmpty ? upgradable.map { BrewPackageRef(name: $0.name, kind: $0.kind) } : packages
        return refs.compactMap { installedPackage(named: $0.name, kind: $0.kind) }
    }

    func packageIDs(of shown: [BrewService]) -> Set<BrewPackage.ID> {
        let names = Set(shown.map(\.name))
        return Set(installed.filter { services.service(for: $0).map { names.contains($0.name) } ?? false }.map(\.id))
    }

    func isInstalled(_ name: String, kind: BrewPackageKind) -> Bool {
        installedPackage(named: name, kind: kind) != nil
    }

    func installedPackage(named name: String, kind: BrewPackageKind) -> BrewPackage? {
        installed.first { $0.kind == kind && ($0.name == name || $0.displayName == name) }
    }

    /// Not while a variable keeps analytics off: brew would record the choice and send nothing (Homebrew 7.0.21).
    var canChangeAnalytics: Bool {
        guard case .loaded(let current) = analytics, current != .keptOffByVariable else { return false }
        return !session.isRunning
    }

    /// Off the main thread: it walks every file. `nil` when nothing was found where Homebrew keeps it: better no figure
    /// than "Zero KB".
    @concurrent
    nonisolated func diskUsage(of package: BrewPackage) async -> Int64? {
        let bytes = client.diskUsage(of: package)
        return bytes > 0 ? bytes : nil
    }

    /// Secondary: the list is shown even when this check fails, and then shows no hidden package.
    static func hiddenPackages(
        client: BrewClient, listed: [BrewPackageKind: [String]]?, loaded: [BrewPackage]
    ) async -> [BrewHiddenPackage] {
        guard let listed else { return [] }
        return (try? await client.hiddenPackages(listed: listed, loaded: loaded)) ?? []
    }
}
