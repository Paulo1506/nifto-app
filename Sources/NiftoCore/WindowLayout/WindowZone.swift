// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

public enum WindowZone: CaseIterable, Sendable {
    case left, right, top, bottom, center, fill, topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, leftTwoThirds, rightTwoThirds

    fileprivate var columns: ClosedRange<CGFloat> {
        switch self {
        case .top, .bottom, .center, .fill: 0...1
        case .left, .topLeft, .bottomLeft: 0...0.5
        case .right, .topRight, .bottomRight: 0.5...1
        case .firstThird: 0...(1 / 3)
        case .centerThird: (1 / 3)...(2 / 3)
        case .lastThird: (2 / 3)...1
        case .leftTwoThirds: 0...(2 / 3)
        case .rightTwoThirds: (1 / 3)...1
        }
    }

    fileprivate var rows: ClosedRange<CGFloat> {
        switch self {
        case .top, .topLeft, .topRight: 0...0.5
        case .bottom, .bottomLeft, .bottomRight: 0.5...1
        case .left, .right, .center, .fill, .firstThird, .centerThird, .lastThird, .leftTwoThirds, .rightTwoThirds:
            0...1
        }
    }
}

/// Every frame here has its origin at the top-left corner of the screen with the menu bar, y growing down: AppKit's
/// must be converted first.
public enum ZoneFrame {

    public static func compute(
        _ zone: WindowZone, in visible: CGRect, margin: CGFloat, windowSize: CGSize
    ) -> CGRect {
        let horizontal = edges(of: zone.columns, from: visible.minX, length: visible.width, margin: margin)
        let vertical = edges(of: zone.rows, from: visible.minY, length: visible.height, margin: margin)
        let area = CGRect(
            roundingMinX: horizontal.min, minY: vertical.min, maxX: horizontal.max, maxY: vertical.max)
        guard zone == .center else { return area }

        let width = min(windowSize.width, area.width)
        let height = min(windowSize.height, area.height)
        // Only the origin is rounded: `rounded()` moves halves away from 0, so with one edge on
        // each side of 0, rounding both would make the window a point larger.
        return CGRect(
            x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(),
            width: width, height: height)
    }

    public static func origin(of size: CGSize, in area: CGRect, zone: WindowZone) -> CGPoint {
        CGPoint(
            x: start(of: size.width, from: area.minX, length: area.width, share: zone.columns),
            y: start(of: size.height, from: area.minY, length: area.height, share: zone.rows))
    }

    private static func start(
        of size: CGFloat, from origin: CGFloat, length: CGFloat, share: ClosedRange<CGFloat>
    ) -> CGFloat {
        let spare = length - size
        guard spare > 0, share.lowerBound > 0 else { return origin }
        return share.upperBound == 1 ? origin + spare : origin + (spare / 2).rounded()
    }

    private static func edges(
        of share: ClosedRange<CGFloat>, from origin: CGFloat, length: CGFloat, margin: CGFloat
    ) -> (min: CGFloat, max: CGFloat) {
        let start = origin + length * share.lowerBound
        let end = origin + length * share.upperBound
        // Half a margin next to another zone, which takes the other half.
        let leading = share.lowerBound == 0 ? margin : margin / 2
        let trailing = share.upperBound == 1 ? margin : margin / 2
        // A large margin on a small screen shrinks, so the zone keeps a quarter of its length.
        let available = (end - start) * 3 / 4
        let scale = leading + trailing > available ? available / (leading + trailing) : 1
        return (start + leading * scale, end - trailing * scale)
    }
}

extension CGRect {
    /// A frame in whole points. Edges are rounded, not sizes: two frames that share an edge still do.
    init(roundingMinX minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat) {
        self.init(
            x: minX.rounded(), y: minY.rounded(),
            width: maxX.rounded() - minX.rounded(), height: maxY.rounded() - minY.rounded())
    }
}
