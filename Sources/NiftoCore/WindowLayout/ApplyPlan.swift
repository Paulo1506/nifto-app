// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

public enum ApplyStep: Equatable {
    case openApp(bundleID: String, saved: [Int])
    case place(saved: Int, live: Int, frame: CGRect)
    case skip(saved: Int, reason: MissReason)
}

public enum MissReason: Equatable, Sendable {
    case appClosed, appNotFound, windowNotFound, appNotAnswering, noPermission, fullScreen
}

public struct ApplyReport: Equatable, Sendable {
    public struct Miss: Equatable, Sendable {
        public let name: String
        public let reason: MissReason

        public init(name: String, reason: MissReason) {
            self.name = name
            self.reason = reason
        }
    }

    public var placed: Int
    public var missed: [Miss]

    public init(placed: Int, missed: [Miss]) {
        self.placed = placed
        self.missed = missed
    }

    public var allPlaced: Bool { missed.isEmpty }
}

public enum ApplyPlan {

    /// `windows` go from front to back, and the screen with the menu bar is the first of `screens`.
    public static func steps(
        for layout: SavedLayout, running: Set<String>, installed: Set<String>, windows: [LiveWindow],
        screens: [LiveScreen]
    ) -> [ApplyStep] {
        let pairs = WindowMatcher.pairs(saved: layout.windows, live: windows)
        let backToFront = layout.windows.indices.sorted { layout.windows[$0].order > layout.windows[$1].order }
        var toOpen: [(bundleID: String, saved: [Int])] = []
        var steps: [ApplyStep] = []

        for index in backToFront {
            let window = layout.windows[index]
            if running.contains(window.bundleID) {
                steps.append(step(for: window, at: index, live: pairs[index], screens: screens))
            } else if !installed.contains(window.bundleID) {
                steps.append(.skip(saved: index, reason: .appNotFound))
            } else if !layout.opensClosedApps {
                steps.append(.skip(saved: index, reason: .appClosed))
            } else if let app = toOpen.firstIndex(where: { $0.bundleID == window.bundleID }) {
                toOpen[app].saved.append(index)
            } else {
                toOpen.append((window.bundleID, [index]))
            }
        }
        return toOpen.map { .openApp(bundleID: $0.bundleID, saved: $0.saved) } + steps
    }

    private static func step(
        for window: SavedWindow, at index: Int, live: LiveWindow?, screens: [LiveScreen]
    ) -> ApplyStep {
        guard let live else { return .skip(saved: index, reason: .windowNotFound) }
        guard !live.isFullScreen else { return .skip(saved: index, reason: .fullScreen) }
        return .place(saved: index, live: live.id, frame: ScreenResolver.frame(of: window, on: screens))
    }
}
