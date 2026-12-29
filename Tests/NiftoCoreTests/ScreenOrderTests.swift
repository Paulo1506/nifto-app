// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing

@testable import NiftoCore

@Suite("ScreenOrder")
struct ScreenOrderTests {
    private static let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let right = CGRect(x: 1440, y: 0, width: 1440, height: 900)
    private static let above = CGRect(x: 0, y: -900, width: 1440, height: 900)

    @Test func orderWithTie() {
        #expect(ScreenOrder.sorted([Self.right, Self.main, Self.above]) == [2, 1, 0])
    }

    @Test func wrapsAndSingle() {
        // Left to right: 1, 2, 0.
        let screens = [Self.right, Self.above, Self.main]
        #expect(ScreenOrder.next(after: 1, in: screens) == 2)
        #expect(ScreenOrder.next(after: 0, in: screens) == 1)
        #expect(ScreenOrder.previous(before: 2, in: screens) == 1)
        #expect(ScreenOrder.previous(before: 1, in: screens) == 0)
        #expect(ScreenOrder.next(after: 0, in: [Self.main]) == nil)
        #expect(ScreenOrder.previous(before: 0, in: [Self.main]) == nil)
    }

    /// The second screen, last in the order, holds most of the window.
    @Test(arguments: [
        // 70 % of it.
        (CGRect(x: 1140, y: 100, width: 1000, height: 500), right),
        // The wider part is on the first screen, 600 × 200, the larger one on the second, 400 × 500.
        (CGRect(x: 840, y: 700, width: 1000, height: 500), CGRect(x: 1440, y: 0, width: 2560, height: 1440)),
    ])
    func holdingMost(_ window: CGRect, _ second: CGRect) {
        #expect(ScreenPick.holdingMost(of: window, screens: [Self.main, second]) == 1)
    }

    @Test(arguments: [
        (main, []),
        (CGRect(x: -10_000, y: 10_222, width: 800, height: 600), [main, right]),
        // Against the right edge, without overlapping it.
        (CGRect(x: 1440, y: 0, width: 800, height: 600), [main]),
    ])
    func noScreens(_ window: CGRect, _ screens: [CGRect]) {
        #expect(ScreenPick.holdingMost(of: window, screens: screens) == nil)
    }

    @Test(arguments: [
        // The title bar on the first screen, the larger part on the second.
        (CGRect(x: 100, y: 800, width: 600, height: 700), 0),
        // The wider part of the title bar on the second.
        (CGRect(x: -400, y: 850, width: 600, height: 700), 1),
        // The title bar out of both.
        (CGRect(x: 100, y: -50, width: 600, height: 300), 0),
        (CGRect(x: 5000, y: 0, width: 600, height: 300), nil),
    ])
    func holdingTitleBar(_ window: CGRect, _ expected: Int?) {
        let second = CGRect(x: -1000, y: 850, width: 3000, height: 1000)
        let first = CGRect(x: 0, y: 0, width: 1440, height: 850)
        #expect(ScreenPick.holdingTitleBar(of: window, screens: [first, second]) == expected)
    }

    @Test(arguments: [
        (CGRect(x: 840, y: 100, width: 600, height: 300), true),
        (CGRect(x: 841, y: 100, width: 600, height: 300), false),
        // On the other screen only, then on none.
        (CGRect(x: 1500, y: 100, width: 600, height: 300), false),
        (CGRect(x: 100, y: 900, width: 600, height: 300), false),
    ])
    func isOnlyOn(_ window: CGRect, _ expected: Bool) {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let other = CGRect(x: 1440, y: 0, width: 1000, height: 900)
        #expect(ScreenPick.isOnlyOn(screen, window, screens: [screen, other]) == expected)
    }

    @Test(arguments: [
        (CGRect(x: 900, y: 0, width: 300, height: 200), CGRect(x: 700, y: 30, width: 300, height: 200)),
        (CGRect(x: 100, y: 100, width: 2000, height: 200), CGRect(x: 0, y: 100, width: 1000, height: 200)),
        (CGRect(x: 100, y: 100, width: 300, height: 2000), CGRect(x: 100, y: 30, width: 300, height: 770)),
    ])
    func shrinkInside(_ frame: CGRect, _ expected: CGRect) {
        let visible = CGRect(x: 0, y: 30, width: 1000, height: 770)
        #expect(FrameFit.shrinkInside(frame, visible: visible) == expected)
    }

    @Test(arguments: [([main, right], 0), ([right, main], 1)])
    func equalSharesTakeTheFirstScreen(_ screens: [CGRect], _ expected: Int) {
        let window = CGRect(x: 1040, y: 100, width: 800, height: 600)
        #expect(ScreenPick.holdingMost(of: window, screens: screens) == expected)
    }

    @Test(arguments: [
        // The left half stays the left half.
        (CGRect(x: 0, y: 25, width: 720, height: 875), CGRect(x: 1440, y: -200, width: 1280, height: 1415)),
        // 360 / 1440 = 1/4 across, 175 / 875 = 1/5 down.
        (CGRect(x: 360, y: 200, width: 720, height: 350), CGRect(x: 2080, y: 83, width: 1280, height: 566)),
        // 100 × 2560 / 1440 = 177.8: whole points.
        (CGRect(x: 100, y: 25, width: 720, height: 875), CGRect(x: 1618, y: -200, width: 1280, height: 1415)),
    ])
    func relativeMove(_ window: CGRect, _ expected: CGRect) {
        let start = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let destination = CGRect(x: 1440, y: -200, width: 2560, height: 1415)
        #expect(ScreenMove.relative(window, from: start, to: destination) == expected)
        #expect(ScreenMove.relative(expected, from: destination, to: start) == window)
    }

    /// The usable part of a screen on the right of the main one.
    private static let usable = CGRect(x: 1440, y: 25, width: 1440, height: 875)

    @Test(arguments: [
        // Past the right, bottom, left and top edges.
        (CGRect(x: 2440, y: 100, width: 600, height: 400), CGPoint(x: 2280, y: 100)),
        (CGRect(x: 1540, y: 700, width: 600, height: 400), CGPoint(x: 1540, y: 500)),
        (CGRect(x: 1390, y: 100, width: 600, height: 400), CGPoint(x: 1440, y: 100)),
        (CGRect(x: 1540, y: 0, width: 600, height: 400), CGPoint(x: 1540, y: 25)),
        // Already inside.
        (CGRect(x: 1540, y: 100, width: 600, height: 400), CGPoint(x: 1540, y: 100)),
    ])
    func keepInside(_ actual: CGRect, _ origin: CGPoint) {
        #expect(FrameFit.keepInside(actual, visible: Self.usable) == CGRect(origin: origin, size: actual.size))
    }

    @Test(arguments: [
        (CGRect(x: 1640, y: 100, width: 1600, height: 400), CGPoint(x: 1440, y: 100)),
        (CGRect(x: 1640, y: 100, width: 600, height: 1000), CGPoint(x: 1640, y: 25)),
        (CGRect(x: 1640, y: 100, width: 1600, height: 1000), CGPoint(x: 1440, y: 25)),
    ])
    func oversizedKeepsTopLeft(_ actual: CGRect, _ origin: CGPoint) {
        #expect(FrameFit.keepInside(actual, visible: Self.usable) == CGRect(origin: origin, size: actual.size))
    }
}
