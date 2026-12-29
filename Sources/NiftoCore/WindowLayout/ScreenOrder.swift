// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

public enum ScreenOrder {

    static func sorted(_ frames: [CGRect]) -> [Int] {
        frames.indices.sorted { (frames[$0].minX, frames[$0].minY) < (frames[$1].minX, frames[$1].minY) }
    }

    public static func next(after index: Int, in frames: [CGRect]) -> Int? {
        neighbor(of: index, offset: 1, in: frames)
    }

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

public enum ScreenPick {

    public static func holdingMost(of window: CGRect, screens: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for index in ScreenOrder.sorted(screens) {
            let shared = window.intersection(screens[index])
            let area = shared.width * shared.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    public static func holdingTitleBar(of window: CGRect, screens: [CGRect]) -> Int? {
        let topEdge = CGRect(x: window.minX, y: window.minY, width: window.width, height: 1)
        return holdingMost(of: topEdge, screens: screens) ?? holdingMost(of: window, screens: screens)
    }

    public static func isOnlyOn(_ screen: CGRect, _ window: CGRect, screens: [CGRect]) -> Bool {
        screens.filter { $0.intersects(window) } == [screen]
    }
}

public enum ScreenMove {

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

public enum FrameFit {

    /// On an axis where the window is too large, it starts at the left or top edge: the title bar stays in view.
    public static func keepInside(_ actual: CGRect, visible: CGRect) -> CGRect {
        CGRect(
            x: max(visible.minX, min(actual.minX, visible.maxX - actual.width)),
            y: max(visible.minY, min(actual.minY, visible.maxY - actual.height)),
            width: actual.width, height: actual.height)
    }

    public static func shrinkInside(_ frame: CGRect, visible: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, visible.width), height: min(frame.height, visible.height))
        return keepInside(CGRect(origin: frame.origin, size: size), visible: visible)
    }
}
