// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Observation

@Observable
final class BrewSettingsStore {
    private(set) var lastKnown = BrewEnvSettings.none
    @ObservationIgnored private var reads = ReadOrder()

    private let client: BrewClient

    init(client: BrewClient) {
        self.client = client
    }

    /// nil when brew gave no answer: `lastKnown` then keeps the one before.
    @discardableResult
    func read() async -> BrewEnvSettings? {
        let read = reads.start()
        guard let answer = try? await client.envSettings() else { return nil }
        if !Task.isCancelled, reads.canShow(read) {
            lastKnown = answer
        }
        return answer
    }
}
