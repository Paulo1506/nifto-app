// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// Converts between AppKit's screen coordinates and the ones accessibility and CoreGraphics use.
///
/// AppKit's origin is the bottom-left corner of the screen with the menu bar, y growing up. The
/// other origin is the top-left corner of that screen, y growing down. The same conversion works
/// both ways.
///
/// `mainScreenHeight` is the height of `NSScreen.screens[0]`, read at each use because the user can
/// change the screens. Not `NSScreen.main`: that is the screen with the key window.
public enum CoordinateFlip {

    /// The same rectangle in the other space.
    public static func flip(_ rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        // `- rect.height`: a rectangle starts at its bottom edge in AppKit, at its top edge in the other space.
        CGRect(
            x: rect.minX, y: mainScreenHeight - rect.minY - rect.height, width: rect.width, height: rect.height)
    }

    /// The same point in the other space.
    public static func flip(_ point: CGPoint, mainScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainScreenHeight - point.y)
    }
}
