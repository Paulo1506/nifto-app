// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// The actions on Homebrew's sources. Each change is checked on the sources read after it: brew's exit code
/// alone does not say that the source is there, or trusted.
extension HomebrewModule {
    /// Reads the sources. When this read finds a change (made in Terminal), reads the packages again too: brew may
    /// now show one it hid, or hide another. Not each time, since that read is the longer one and disables the
    /// buttons meanwhile.
    func readSources() {
        launch { module in
            guard await module.taps.read() else { return }
            module.reload()
        }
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
