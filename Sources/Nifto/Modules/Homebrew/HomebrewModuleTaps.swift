// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// The actions on Homebrew's sources. Each change is checked on the sources read after it: brew's exit code
/// alone does not say that the source is there, or trusted.
extension HomebrewModule {
    func readSources() {
        launch { await $0.taps.read() }
    }

    /// `remote`: the git address, nil for the default one on GitHub. A source already there is not an error.
    func addSource(_ name: String, remote: String?) {
        changeSources(
            { try .addSource(name, remote: remote) },
            problem: { $0.contains(source: name) ? nil : String(localized: "Homebrew did not add \(name).") })
    }

    func trust(_ target: BrewTrustTarget) {
        changeSources(
            { .trust(target) },
            problem: {
                $0.lists(target) ? nil : String(localized: "\(target.shortName) is not in Homebrew's trust list.")
            })
    }

    func untrust(_ target: BrewTrustTarget) {
        changeSources(
            { .untrust(target) },
            problem: {
                $0.lists(target) ? String(localized: "\(target.shortName) is still in Homebrew's trust list.") : nil
            })
    }

    /// Runs the command, then shows in the banner what `problem` finds in the sources read after it.
    private func changeSources(
        _ command: @escaping () throws -> BrewWrite, problem: @escaping (TapsStore.Sources) -> String?
    ) {
        launch { module in
            let write: BrewWrite
            do {
                write = try command()
            } catch {
                module.session.report(error)
                return
            }
            // Failed or refused: the banner already says so. Stopped: not an error.
            guard case .succeeded? = await module.perform([write]), !Task.isCancelled else { return }
            guard let sources = module.taps.sources else {
                module.session.show(String(localized: "Nifto could not read the sources from Homebrew."))
                return
            }
            if let message = problem(sources) { module.session.show(message) }
        }
    }
}
