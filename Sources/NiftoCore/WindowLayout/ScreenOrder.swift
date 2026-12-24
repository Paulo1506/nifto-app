// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// The order the user moves a window through the screens: left to right, then top to bottom.
public enum ScreenOrder {

    /// The indexes of `frames`, in order.
    static func sorted(_ frames: [CGRect]) -> [Int] {
        frames.indices.sorted { (frames[$0].minX, frames[$0].minY) < (frames[$1].minX, frames[$1].minY) }
    }

    /// The screen after `index`, the first one after the last; `nil` with a single screen.
    public static func next(after index: Int, in frames: [CGRect]) -> Int? {
        neighbor(of: index, offset: 1, in: frames)
    }

    /// The screen before `index`, the last one before the first; `nil` with a single screen.
    public static func previous(before index: Int, in frames: [CGRect]) -> Int? {
        neighbor(of: index, offset: -1, in: frames)
    }

    private static func neighbor(of index: Int, offset: Int, in frames: [CGRect]) -> Int? {
        let order = sorted(frames)
        guard order.count > 1, let position = order.firstIndex(of: index) else { return nil }
        // `+ order.count`: in Swift, `%` keeps the sign, so -1 would stay -1.
        return order[(position + offset + order.count) % order.count]
    }
}

/// Finds the screen a window belongs to.
public enum ScreenPick {

    /// The index of the screen holding most of the window's area; on equal shares, the first in
    /// `ScreenOrder`. `nil` when no screen overlaps the window.
    public static func holdingMost(of window: CGRect, screens: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for index in ScreenOrder.sorted(screens) {
            let shared = window.intersection(screens[index])
            let area = shared.width * shared.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}

/// Moves a window from one screen to another.
public enum ScreenMove {

    /// The frame that takes the same fractions of `to` as `window` takes of `from`, in whole points.
    public static func relative(_ window: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let scaleX = to.width / from.width
        let scaleY = to.height / from.height
        return CGRect(
            roundingMinX: to.minX + (window.minX - from.minX) * scaleX,
            minY: to.minY + (window.minY - from.minY) * scaleY,
            maxX: to.minX + (window.maxX - from.minX) * scaleX,
            maxY: to.minY + (window.maxY - from.minY) * scaleY)
    }
}

/// Corrects the frame of a window that did not take the size it was given.
public enum FrameFit {

    /// Moves `actual` inside `visible`, keeping its size. On an axis where it is larger than
    /// `visible`, it starts at the left or top edge, so the title bar stays in view.
    public static func keepInside(_ actual: CGRect, visible: CGRect) -> CGRect {
        CGRect(
            x: max(visible.minX, min(actual.minX, visible.maxX - actual.width)),
            y: max(visible.minY, min(actual.minY, visible.maxY - actual.height)),
            width: actual.width, height: actual.height)
    }
}
