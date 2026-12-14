// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// What cleaning up would do, from the two analyses (with and without every downloaded file),
/// the unused dependencies and their services: the Maintenance summary, the confirmation and
/// the cleanup itself all read it, so they agree.
struct CleanupChoice {
    let standard: BrewCleanupPreview
    /// The same analysis with every downloaded file (`--prune=all`).
    let full: BrewCleanupPreview?
    /// As `brew autoremove --dry-run` prints them: a tap formula by its full name.
    let unused: [String]
    /// The services, read with the analysis: those of the unused dependencies are stopped first.
    let services: ServicesStore.Content
    /// The box "Also delete all downloaded files in the cache".
    let pruneAll: Bool

    /// What will go, one sentence each in the confirmation.
    enum Part: Equatable {
        case oldVersions, cachedFiles, allDownloads, unusedDependencies
    }

    /// The Maintenance summary, before anything is ticked.
    enum Summary: Equatable {
        /// Space brew would free, and how many unused dependencies go with it.
        case freed(String, unused: Int)
        case unusedOnly(Int)
        /// Old versions or files whose total brew did not print (zero bytes).
        case noTotal
        /// Only downloaded files, which go only with the box: their total, when brew gave it.
        case downloads(String?)
        case nothing
    }

    /// The analysis that matches the box, so the list shows what will go.
    var preview: BrewCleanupPreview { pruneAll ? full ?? standard : standard }

    var canCleanUp: Bool { Self.hasWork(preview) || !unused.isEmpty }

    var parts: [Part] {
        guard canCleanUp else { return [] }
        var parts: [Part] = []
        if !preview.oldVersions.isEmpty { parts.append(.oldVersions) }
        // brew may print a total for files it does not list one by one ("Would prune").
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

    /// The unused dependencies by the name brew removes them by and their service is named
    /// after (`BrewWrite.removeUnused`): the lines and the notes show it.
    var unusedNames: [String] { unused.map(BrewPackageRef.shortName) }

    /// The service brew would leave behind when this unused dependency goes, loaded or starting
    /// with the session: its line shows its state.
    func serviceLeftBehind(by name: String) -> BrewService? {
        guard case .read(let services) = services else { return nil }
        return services.first { $0.name == name && $0.isLeftBehindByUninstall }
    }

    /// Stopped before the unused dependencies are uninstalled, as Uninstall does.
    var servicesToStop: [BrewService] {
        unusedNames.compactMap(serviceLeftBehind).filter(\.canBeStoppedByNifto)
    }

    /// Started by an administrator: they stay loaded, and the confirmation gives the command.
    var administratorServices: [BrewService] {
        unusedNames.compactMap(serviceLeftBehind).filter { !$0.canBeStoppedByNifto }
    }

    /// Nobody knows whether an unused dependency has a service: brew's answer could not be
    /// read (or was not read yet, which only a cancelled analysis leaves, since it reads them).
    var servicesUnknown: Bool {
        guard !unused.isEmpty else { return false }
        if case .read = services { return false }
        return true
    }

    /// A service of an unused dependency is stopped or left loaded: the user chose to clean
    /// up, not that, so "Clean Up" takes the destructive style.
    var affectsServices: Bool { !servicesToStop.isEmpty || !administratorServices.isEmpty }

    /// The confirmation may say "No package you use is affected.": not when a service of an
    /// unused dependency is loaded or registered (something the user may use), nor when the
    /// services could not be read.
    var touchesNothingInUse: Bool { !servicesUnknown && !affectsServices }

    /// The brew commands: `brew cleanup`, then the unused dependencies by name, which the
    /// module runs only once their services are stopped (`servicesToStop`).
    func writes() throws -> [BrewWrite] {
        let unused = unused.isEmpty ? [] : [try BrewWrite.removeUnused(unused)]
        return [.cleanup(pruneAllCache: pruneAll)] + unused
    }

    /// Something to remove in this analysis: listed files, or a total for files brew did
    /// not list.
    static func hasWork(_ preview: BrewCleanupPreview) -> Bool {
        !preview.items.isEmpty || preview.freedSpace != nil
    }
}
