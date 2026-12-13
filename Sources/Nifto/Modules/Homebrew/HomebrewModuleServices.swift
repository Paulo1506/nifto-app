// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// The service actions the views call. The work itself is the store's (`ServicesStore`); the
/// module starts it as one of its tasks, so turning the module off stops it.
extension HomebrewModule {
    /// Starts, stops or restarts services, or changes whether they start with the session.
    /// Each service gets the commands its state calls for (`BrewServiceControl`); the result is
    /// read back from brew, which reports some refusals with a warning and exit 0.
    func control(_ control: BrewServiceControl, _ targets: [BrewService]) {
        let applicable = targets.filter(control.applies)
        guard !applicable.isEmpty else { return }
        launch { module in
            await module.services.run(
                { try control.writes(for: applicable) }, on: applicable, isDone: control.isDone(by:))
        }
    }

    /// Reads the services again: when the window comes back to the front and when the Services
    /// filter is chosen, since a service can stop or crash outside Nifto.
    func readServices() {
        launch { await $0.services.read() }
    }
}
