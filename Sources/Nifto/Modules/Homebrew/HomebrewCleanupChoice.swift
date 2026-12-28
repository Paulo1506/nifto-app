// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

struct CleanupChoice {
    let standard: BrewCleanupPreview
    /// The same analysis with every downloaded file (`--prune=all`).
    let full: BrewCleanupPreview?
    /// As `brew autoremove --dry-run` prints them: a tap formula by its full name (Homebrew 7.0.21).
    let unused: [String]
    let services: ServicesStore.Content
    let pruneAll: Bool

    enum Part: Equatable {
        case oldVersions, cachedFiles, allDownloads, unusedDependencies
    }

    enum Summary: Equatable {
        case freed(String, unused: Int)
        case unusedOnly(Int)
        /// Old versions or files whose total brew did not print (zero bytes).
        case noTotal
        /// Only downloaded files, which go only with the box: their total, when brew gave it.
        case downloads(String?)
        case nothing
    }

    var preview: BrewCleanupPreview { pruneAll ? full ?? standard : standard }

    var canCleanUp: Bool { Self.hasWork(preview) || !unused.isEmpty }

    var parts: [Part] {
        guard canCleanUp else { return [] }
        var parts: [Part] = []
        if !preview.oldVersions.isEmpty { parts.append(.oldVersions) }
        // brew may print a total for files it does not list one by one ("Would prune", Homebrew 7.0.21).
        if !preview.cachedFiles.isEmpty || (preview.items.isEmpty && preview.freedSpace != nil) {
            parts.append(pruneAll ? .allDownloads : .cachedFiles)
        }
        if !unused.isEmpty { parts.append(.unusedDependencies) }
        return parts
    }

    var summary: Summary {
        switch (standard.freedSpace, unused.isEmpty) {
        case (let freed?, _): .freed(freed, unused: unused.count)
        case (nil, false): .unusedOnly(unused.count)
        case (nil, true) where !standard.items.isEmpty: .noTotal
        case (nil, true): full.map(Self.hasWork) == true ? .downloads(full?.freedSpace) : .nothing
        }
    }

    /// The name brew removes them by, and their service is named after.
    var unusedNames: [String] { unused.map(BrewPackageRef.shortName) }

    func serviceLeftBehind(by name: String) -> BrewService? {
        guard case .read(let services) = services else { return nil }
        return services.first { $0.name == name && $0.isLeftBehindByUninstall }
    }

    var servicesToStop: [BrewService] {
        unusedNames.compactMap(serviceLeftBehind).filter(\.canBeStoppedByNifto)
    }

    var administratorServices: [BrewService] {
        unusedNames.compactMap(serviceLeftBehind).filter { !$0.canBeStoppedByNifto }
    }

    var servicesUnknown: Bool {
        guard !unused.isEmpty else { return false }
        if case .read = services { return false }
        return true
    }

    var affectsServices: Bool { !servicesToStop.isEmpty || !administratorServices.isEmpty }

    var touchesNothingInUse: Bool { !servicesUnknown && !affectsServices }

    func writes() throws -> [BrewWrite] {
        let unused = unused.isEmpty ? [] : [try BrewWrite.removeUnused(unused)]
        return [.cleanup(pruneAllCache: pruneAll)] + unused
    }

    static func hasWork(_ preview: BrewCleanupPreview) -> Bool {
        !preview.items.isEmpty || preview.freedSpace != nil
    }
}
