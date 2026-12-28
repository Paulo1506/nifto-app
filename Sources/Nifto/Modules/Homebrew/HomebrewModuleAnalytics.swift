// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore

extension HomebrewModule {

    /// A new read replaces one still running, so an older answer never lands last.
    func loadAnalytics() {
        analyticsLoad?.cancel()
        analyticsLoad = launch { await $0.performLoadAnalytics() }
    }

    /// The choice shows at once, then what brew reports replaces it: its exit code alone proves nothing, it skips the
    /// write without its git config (`settings.rb:31`, Homebrew 7.0.21).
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

    func performLoadAnalytics() async {
        let read = try? await client.analytics()
        // `try?` also swallows a cancellation: a module turned off writes nothing.
        guard !Task.isCancelled else { return }
        analytics = read.map(AnalyticsSetting.loaded) ?? .unreadable
    }
}
