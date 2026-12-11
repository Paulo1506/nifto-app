// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// Values the module shows, apart from its state machine.
extension HomebrewModule {
    struct SearchResults: Equatable {
        let query: String
        let packages: [BrewPackage]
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
