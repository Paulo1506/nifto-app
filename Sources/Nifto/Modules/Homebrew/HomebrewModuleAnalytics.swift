// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

/// Homebrew's analytics setting, read and changed from Settings › Homebrew.
extension HomebrewModule {

    /// Reads Homebrew's analytics setting (two quick reads, no network). A new read replaces
    /// one still running, so an older answer never lands last.
    func loadAnalytics() {
        analyticsLoad?.cancel()
        analyticsLoad = launch { await $0.performLoadAnalytics() }
    }

    /// The new state shows at once; what stays is what brew reports afterwards (its exit code
    /// alone proves nothing: it skips the write without its git config).
    func setAnalytics(_ enabled: Bool) {
        guard canChangeAnalytics else { return }
        analyticsLoad?.cancel()
        let asked: BrewAnalytics = enabled ? .on : .off
        analytics = .loaded(asked)
        analyticsChangeFailed = false
        launch { module in
            // Refused (another command started meanwhile): nothing ran, so nothing reloaded it.
            if case .refused? = await module.perform([.analytics(enabled: enabled)]) {
                await module.performLoadAnalytics()
            }
            guard !Task.isCancelled else { return }
            module.analyticsChangeFailed = module.analytics != .loaded(asked)
        }
    }

    /// Quiet on failure: Settings says it could not be read; the rest of the module works on.
    func performLoadAnalytics() async {
        let read = try? await client.analytics()
        // `try?` also swallows a cancellation: a module turned off writes nothing.
        guard !Task.isCancelled else { return }
        analytics = read.map(AnalyticsSetting.loaded) ?? .unreadable
    }
}
