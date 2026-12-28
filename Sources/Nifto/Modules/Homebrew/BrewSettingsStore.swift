// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Observation

@Observable
final class BrewSettingsStore {
    private(set) var lastKnown = BrewEnvSettings.none
    @ObservationIgnored private var readsStarted = 0
    @ObservationIgnored private var shownRead = 0

    private let client: BrewClient

    init(client: BrewClient) {
        self.client = client
    }

    /// nil when brew gave no answer: `lastKnown` then keeps the one before.
    @discardableResult
    func read() async -> BrewEnvSettings? {
        readsStarted += 1
        let read = readsStarted
        guard let answer = try? await client.envSettings() else { return nil }
        if !Task.isCancelled, read > shownRead {
            shownRead = read
            lastKnown = answer
        }
        return answer
    }
}
