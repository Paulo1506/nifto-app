// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension HomebrewModule {
    static let descriptor = ModuleDescriptor(
        id: "homebrew",
        name: LocalizedStringResource("Homebrew"),
        summary: LocalizedStringResource("Update, clean and install packages"),
        symbol: "mug",
        permissions: [],
        enabledByDefault: true
    )

    static func requirement() -> UnmetRequirement? {
        guard BrewClient.locate() == nil else { return nil }
        return UnmetRequirement(
            message: "Homebrew is not installed",
            actionTitle: "Get Homebrew",
            url: URL(string: "https://brew.sh")
        )
    }

    struct SearchResults: Equatable {
        let query: String
        let matches: BrewSearchMatches
        let limit: Int
        let packages: [BrewPackage]
        /// Found and installed when brew searched, as the list had them: one uninstalled since
        /// still shows, to install, until the search runs again.
        let installedFound: [BrewPackage]

        /// brew ignores case, spaces and most punctuation ("async io" finds "Async I/O") and lists aliases ("python3"
        /// for python@3.15): the list's own text match misses some of them (Homebrew 7.0.21).
        var foundIDs: Set<BrewPackage.ID> { Set((packages + installedFound).map(\.id)) }
    }

    struct SearchRequest {
        let query: String
        var limit: Int

        func isAnswered(by results: SearchResults?) -> Bool {
            results?.query == query
        }
    }

    struct MoreResults: Equatable {
        let shown: Int
        let found: Int
    }

    enum DoctorResult {
        case healthy
        case foundPossibleProblems
    }

    enum AnalyticsSetting: Equatable {
        case notLoaded
        case unreadable
        case loaded(BrewAnalytics)
    }
}
