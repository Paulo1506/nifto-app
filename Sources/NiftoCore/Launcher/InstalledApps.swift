// SPDX-License-Identifier: GPL-3.0-or-later

import Dispatch
import Synchronization

public final class InstalledApps: Sendable {
    private struct State {
        var last: [InstalledApp] = []
        var reading: Task<[InstalledApp], Never>?
    }

    private let places: AppPlaces
    private let disk: any AppDisk
    private let workspace: any AppWorkspace
    private let state = Mutex(State())

    public convenience init(workspace: any AppWorkspace) {
        self.init(places: .standard, disk: LiveAppDisk(), workspace: workspace)
    }

    init(places: AppPlaces, disk: any AppDisk, workspace: any AppWorkspace) {
        self.places = places
        self.disk = disk
        self.workspace = workspace
    }

    public var last: [InstalledApp] { state.withLock { $0.last } }

    public func read() async -> [InstalledApp] {
        let reading = state.withLock { state in
            if let reading = state.reading { return reading }
            let reading = Task {
                // The disk may be slow: the few threads that Swift tasks share are not kept waiting.
                await withCheckedContinuation { done in
                    DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: self.readNow()) }
                }
            }
            state.reading = reading
            return reading
        }
        return await reading.value
    }

    private func readNow() -> [InstalledApp] {
        let apps = InstalledAppsReading(places: places, disk: disk, workspace: workspace).apps()
        state.withLock { state in
            state.last = apps
            state.reading = nil
        }
        return apps
    }
}
