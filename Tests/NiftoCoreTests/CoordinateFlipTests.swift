// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing

@testable import NiftoCore

@Suite("CoordinateFlip")
struct CoordinateFlipTests {
    private static let mainScreenHeight: CGFloat = 900

    @Test func fullHeightLeftHalf() {
        let half = CGRect(x: 0, y: 0, width: 720, height: 900)
        #expect(CoordinateFlip.flip(half, mainScreenHeight: Self.mainScreenHeight) == half)
    }

    @Test(arguments: [
        (CGRect(x: 100, y: 100, width: 200, height: 50), CGRect(x: 100, y: 750, width: 200, height: 50)),
        // On a screen to the left of the main one.
        (CGRect(x: -300, y: 100, width: 200, height: 50), CGRect(x: -300, y: 750, width: 200, height: 50)),
    ])
    func ordinaryRect(_ rect: CGRect, _ expected: CGRect) {
        #expect(CoordinateFlip.flip(rect, mainScreenHeight: Self.mainScreenHeight) == expected)
    }

    @Test func screenAboveMain() {
        let above = CGRect(x: 0, y: 900, width: 1440, height: 900)
        #expect(
            CoordinateFlip.flip(above, mainScreenHeight: Self.mainScreenHeight)
                == CGRect(x: 0, y: -900, width: 1440, height: 900))
    }

    @Test(arguments: [
        CGRect(x: 100, y: 100, width: 200, height: 50),
        CGRect(x: -300, y: 900, width: 1440, height: 900),
    ])
    func flipIsItsOwnInverse(_ rect: CGRect) {
        let flipped = CoordinateFlip.flip(rect, mainScreenHeight: Self.mainScreenHeight)
        #expect(CoordinateFlip.flip(flipped, mainScreenHeight: Self.mainScreenHeight) == rect)
    }

    @Test(arguments: [
        (CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 900)),
        (CGPoint(x: 10, y: 100), CGPoint(x: 10, y: 800)),
    ])
    func pointFlip(_ point: CGPoint, _ expected: CGPoint) {
        #expect(CoordinateFlip.flip(point, mainScreenHeight: Self.mainScreenHeight) == expected)
    }
}
