// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// A screen connected now.
public struct LiveScreen: Equatable, Sendable {
    /// `nil` when macOS gave no identifier for it.
    public let uuid: String?
    /// The part of the screen without the menu bar and the Dock, in the space of `ZoneFrame`.
    public let visibleFrame: CGRect

    public init(uuid: String?, visibleFrame: CGRect) {
        self.uuid = uuid
        self.visibleFrame = visibleFrame
    }
}

/// Finds where a saved window goes on the screens connected now.
enum ScreenResolver {

    /// The frame to give `window`. The first of `screens` is the one with the menu bar.
    static func frame(of window: SavedWindow, on screens: [LiveScreen]) -> CGRect {
        guard let main = screens.first else { return window.frame }
        let saved = window.screenFrame
        let found = screen(of: window, in: screens)
        let visible = (found ?? main).visibleFrame

        // An empty area has no fractions to keep: dividing by its size gives infinite numbers.
        guard !saved.isEmpty else { return FrameFit.keepInside(window.frame, visible: visible) }
        // Nothing changed: the frame is not even rounded.
        guard visible != saved else { return window.frame }

        let moved = ScreenMove.relative(window.frame, from: saved, to: visible)
        // On a screen that was found, a window the user left partly outside stays so.
        return found == nil ? FrameFit.keepInside(moved, visible: visible) : moved
    }

    /// The screen with the saved identifier, or else one of the same size, in case it is the same
    /// screen under a new identifier.
    private static func screen(of window: SavedWindow, in screens: [LiveScreen]) -> LiveScreen? {
        let saved = window.screenFrame
        // Two unknown identifiers are equal in Swift (`nil == nil`), but say nothing about the screens.
        let sameUUID = screens.filter { $0.uuid != nil && $0.uuid == window.screenUUID }
        let sameSize = screens.filter { $0.visibleFrame.size == saved.size }
        return closest(to: saved, in: sameUUID) ?? closest(to: saved, in: sameSize)
    }

    /// Of several screens with the same identifier or size, the one nearest to the saved place.
    private static func closest(to saved: CGRect, in screens: [LiveScreen]) -> LiveScreen? {
        func distance(_ screen: LiveScreen) -> CGFloat {
            hypot(screen.visibleFrame.minX - saved.minX, screen.visibleFrame.minY - saved.minY)
        }
        return screens.min { distance($0) < distance($1) }
    }
}
