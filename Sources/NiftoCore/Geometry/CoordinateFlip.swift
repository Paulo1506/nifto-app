// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// AppKit's origin is the bottom-left corner of the screen with the menu bar, y growing up. Accessibility and
/// CoreGraphics start at its top-left corner, y growing down.
///
/// `mainScreenHeight` is the height of `NSScreen.screens[0]`, not of `NSScreen.main`: that is the screen with the key
/// window.
public enum CoordinateFlip {

    public static func flip(_ rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        // `- rect.height`: a rectangle starts at its bottom edge in AppKit, at its top edge in the other space.
        CGRect(
            x: rect.minX, y: mainScreenHeight - rect.minY - rect.height, width: rect.width, height: rect.height)
    }

    public static func flip(_ point: CGPoint, mainScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainScreenHeight - point.y)
    }
}
