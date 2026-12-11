// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// Values the module shows, apart from its state machine.
extension HomebrewModule {
    struct SearchResults: Equatable {
        let query: String
        /// Every name brew found, to show more of them without searching again.
        let matches: BrewSearchMatches
        /// How many names per search and per kind have their details (Show More adds more).
        let limit: Int
        /// Found and not installed, with their details.
        let packages: [BrewPackage]
        /// Found and installed when brew searched, as the list had them: one uninstalled since
        /// still shows, to install, until the search runs again.
        let installedFound: [BrewPackage]

        /// Every package brew found, installed or not when it searched. brew ignores case,
        /// spaces and most punctuation ("async io" finds "Async I/O") and lists aliases
        /// ("python3" for python@3.15): the list's own text match misses some of them.
        var foundIDs: Set<BrewPackage.ID> { Set((packages + installedFound).map(\.id)) }
    }

    /// The search the user asked for, running or on screen: what a command that changes the
    /// packages runs again, even when an older search is still the one shown.
    struct SearchRequest {
        let query: String
        /// How many names per search and per kind get their details.
        var limit: Int

        /// Whether `results` answer this request, whatever their limit.
        func isAnswered(by results: SearchResults?) -> Bool {
            results?.query == query
        }
    }

    /// How much of a search the list shows, when it does not show everything.
    struct MoreResults: Equatable {
        let shown: Int
        let found: Int
    }

    enum DoctorResult {
        case healthy
        /// Warnings, listed in the output: advice, not a failure.
        case foundPossibleProblems
    }

    /// Homebrew's analytics setting as Settings › Homebrew shows it.
    enum AnalyticsSetting: Equatable {
        case notLoaded
        /// brew's answer was not one Nifto knows, or brew failed: the switch is unavailable.
        case unreadable
        case loaded(BrewAnalytics)
    }
}
