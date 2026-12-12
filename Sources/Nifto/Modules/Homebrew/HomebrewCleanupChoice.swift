// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// What cleaning up would do, from the two analyses (with and without every downloaded file)
/// and the unused dependencies: the Maintenance summary and the confirmation both read it,
/// so they say the same thing.
struct CleanupChoice {
    let standard: BrewCleanupPreview
    /// The same analysis with every downloaded file (`--prune=all`).
    let full: BrewCleanupPreview?
    let unused: [String]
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

    /// Something to remove in this analysis: listed files, or a total for files brew did
    /// not list.
    static func hasWork(_ preview: BrewCleanupPreview) -> Bool {
        !preview.items.isEmpty || preview.freedSpace != nil
    }
}
