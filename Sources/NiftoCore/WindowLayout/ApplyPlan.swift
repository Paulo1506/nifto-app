// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// One thing to do to apply a layout. `saved` is an index in `SavedLayout.windows`.
public enum ApplyStep: Equatable {
    /// These windows have no place yet: the plan is made again once the app is open.
    case openApp(bundleID: String, saved: [Int])
    /// `live` is the `id` of a `LiveWindow`.
    case place(saved: Int, live: Int, frame: CGRect)
    case skip(saved: Int, reason: MissReason)
}

/// Why a window of a layout was not placed.
public enum MissReason: Equatable, Sendable {
    case appClosed, appNotFound, windowNotFound, appNotAnswering, noPermission, fullScreen
}

/// What applying a layout did.
public struct ApplyReport: Equatable, Sendable {
    public struct Miss: Equatable, Sendable {
        /// The name of the window's app.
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

/// Decides what to do to put the windows of a layout back, without doing it.
public enum ApplyPlan {

    /// The steps, in order: the apps to open, then the windows from back to front, so that the front
    /// one is handled last. Each window of the layout is in exactly one step.
    ///
    /// - Parameters:
    ///   - running: the bundle identifiers of the apps running now.
    ///   - installed: the bundle identifiers of the layout's apps that are on this Mac.
    ///   - windows: the open windows, from front to back.
    ///   - screens: the screens, starting with the one with the menu bar.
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

    /// The step of a window whose app is running.
    private static func step(
        for window: SavedWindow, at index: Int, live: LiveWindow?, screens: [LiveScreen]
    ) -> ApplyStep {
        guard let live else { return .skip(saved: index, reason: .windowNotFound) }
        guard !live.isFullScreen else { return .skip(saved: index, reason: .fullScreen) }
        return .place(saved: index, live: live.id, frame: ScreenResolver.frame(of: window, on: screens))
    }
}
