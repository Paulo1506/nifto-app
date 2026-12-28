// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension HomebrewModule {
    func control(_ control: BrewServiceControl, _ targets: [BrewService]) {
        let applicable = targets.filter(control.applies)
        guard !applicable.isEmpty else { return }
        launch { module in
            await module.services.run(
                { try control.writes(for: applicable) }, on: applicable, isDone: control.isDone(by:))
        }
    }

    func readServices() {
        launch { await $0.services.read() }
    }
}
