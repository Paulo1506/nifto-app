// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore

nonisolated struct LiveAppWorkspace: AppWorkspace {
    func defaultApp(bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { app in
            RunningApp(
                name: app.localizedName, bundleID: app.bundleIdentifier, url: app.bundleURL,
                isRegular: app.activationPolicy == .regular)
        }
    }
}
