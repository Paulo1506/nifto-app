// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing

@testable import Nifto
@testable import NiftoCore

@Suite("LiveAppWorkspace")
struct LiveAppWorkspaceTests {
    @Test func givesThePlaceOfAnApp() {
        let workspace = LiveAppWorkspace()
        #expect(
            workspace.defaultApp(bundleID: "com.apple.finder")?.path == "/System/Library/CoreServices/Finder.app")
        #expect(workspace.defaultApp(bundleID: "org.example.no-such-app") == nil)
    }

    nonisolated private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Both run in every session opened on a screen.
    @Test(.enabled(if: isRunning("com.apple.finder") && isRunning("com.apple.dock")))
    func tellsAppsFromAgents() throws {
        let running = LiveAppWorkspace().runningApps()
        let finder = try #require(running.first { $0.bundleID == "com.apple.finder" })
        let dock = try #require(running.first { $0.bundleID == "com.apple.dock" })

        #expect(finder.isRegular)
        #expect(!dock.isRegular)
        #expect(finder.name == "Finder")
        #expect(finder.url?.path == "/System/Library/CoreServices/Finder.app")
    }
}
