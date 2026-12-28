// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing

@testable import NiftoCore

@Suite("ZoneFrame")
struct ZoneFrameTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private static let windowSize = CGSize(width: 800, height: 600)

    private func frame(_ zone: WindowZone, in visible: CGRect, margin: CGFloat) -> CGRect {
        ZoneFrame.compute(zone, in: visible, margin: margin, windowSize: Self.windowSize)
    }

    private static let expectedFrames: [(WindowZone, CGRect)] = [
        (.left, CGRect(x: 8, y: 8, width: 708, height: 859)),
        (.right, CGRect(x: 724, y: 8, width: 708, height: 859)),
        (.top, CGRect(x: 8, y: 8, width: 1424, height: 426)),
        (.bottom, CGRect(x: 8, y: 442, width: 1424, height: 425)),
        (.center, CGRect(x: 320, y: 138, width: 800, height: 600)),
        (.fill, CGRect(x: 8, y: 8, width: 1424, height: 859)),
        (.topLeft, CGRect(x: 8, y: 8, width: 708, height: 426)),
        (.topRight, CGRect(x: 724, y: 8, width: 708, height: 426)),
        (.bottomLeft, CGRect(x: 8, y: 442, width: 708, height: 425)),
        (.bottomRight, CGRect(x: 724, y: 442, width: 708, height: 425)),
        (.firstThird, CGRect(x: 8, y: 8, width: 468, height: 859)),
        (.centerThird, CGRect(x: 484, y: 8, width: 472, height: 859)),
        (.lastThird, CGRect(x: 964, y: 8, width: 468, height: 859)),
        (.leftTwoThirds, CGRect(x: 8, y: 8, width: 948, height: 859)),
        (.rightTwoThirds, CGRect(x: 484, y: 8, width: 948, height: 859)),
    ]

    @Test(arguments: expectedFrames)
    func fixedZones(_ zone: WindowZone, _ expected: CGRect) {
        #expect(frame(zone, in: Self.screen, margin: 8) == expected)
    }

    /// A zone added to the enum must get its row in the table above.
    @Test func everyZoneHasAnExpectedFrame() {
        #expect(WindowZone.allCases.count == 15)
        #expect(Set(Self.expectedFrames.map(\.0)) == Set(WindowZone.allCases))
    }

    @Test(arguments: [
        (WindowZone.left, CGPoint(x: 10, y: 20)), (.right, CGPoint(x: 80, y: 20)), (.top, CGPoint(x: 10, y: 20)),
        (.bottom, CGPoint(x: 10, y: 170)), (.fill, CGPoint(x: 10, y: 20)), (.bottomRight, CGPoint(x: 80, y: 170)),
        (.topRight, CGPoint(x: 80, y: 20)), (.firstThird, CGPoint(x: 10, y: 20)),
        (.centerThird, CGPoint(x: 45, y: 20)), (.lastThird, CGPoint(x: 80, y: 20)),
        (.leftTwoThirds, CGPoint(x: 10, y: 20)), (.rightTwoThirds, CGPoint(x: 80, y: 20)),
    ])
    func aSmallerWindowGoesToTheEdge(_ zone: WindowZone, _ origin: CGPoint) {
        let area = CGRect(x: 10, y: 20, width: 100, height: 200)
        #expect(ZoneFrame.origin(of: CGSize(width: 30, height: 50), in: area, zone: zone) == origin)
        #expect(ZoneFrame.origin(of: CGSize(width: 130, height: 250), in: area, zone: zone) == area.origin)
    }

    @Test func halvesShareOneMargin() {
        let left = frame(.left, in: Self.screen, margin: 20)
        let right = frame(.right, in: Self.screen, margin: 20)
        #expect(right.minX - left.maxX == 20)
        #expect(left.minX == 20)
        #expect(right.maxX == 1420)
    }

    @Test(arguments: [
        [WindowZone.left, .right],
        [.top, .bottom],
        [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.firstThird, .centerThird, .lastThird],
        [.leftTwoThirds, .lastThird],
        [.firstThird, .rightTwoThirds],
        [.fill],
    ])
    func zeroMarginTiles(_ zones: [WindowZone]) {
        // Sizes that neither 2 nor 3 divides: the rounded edges still have to meet.
        let visible = CGRect(x: -100, y: 25, width: 1441, height: 877)
        let frames = zones.map { frame($0, in: visible, margin: 0) }
        // Inside the frame, no overlap, same total area: nothing is left uncovered.
        #expect(frames.allSatisfy(visible.contains))
        for (index, first) in frames.enumerated() {
            #expect(frames[(index + 1)...].allSatisfy { !first.intersects($0) })
        }
        #expect(frames.reduce(0) { $0 + $1.width * $1.height } == visible.width * visible.height)
    }

    /// The width is short of room, the height is not: only the side margins shrink.
    @Test func quarterFloor() {
        let small = CGRect(x: 0, y: 0, width: 200, height: 200)
        let third = frame(.firstThird, in: small, margin: 40)
        // A quarter of 200 / 3 is 16.7; without the floor, 6.7 would be left.
        #expect(third.width == 17)
        #expect(third.minY == 40)
        #expect(third.height == 120)
    }

    @Test(arguments: [
        // Fits: size kept.
        (screen, CGSize(width: 801, height: 601), CGRect(x: 320, y: 137, width: 801, height: 601)),
        // Too wide, too tall, both: reduced to the usable frame minus the margins.
        (screen, CGSize(width: 2000, height: 600), CGRect(x: 8, y: 138, width: 1424, height: 600)),
        (screen, CGSize(width: 800, height: 2000), CGRect(x: 320, y: 8, width: 800, height: 859)),
        (screen, CGSize(width: 2000, height: 2000), CGRect(x: 8, y: 8, width: 1424, height: 859)),
        // The top edge is above 0 and the bottom one below: rounding both would add a point.
        (
            CGRect(x: 1440, y: -300, width: 2560, height: 1415), CGSize(width: 1200, height: 1000),
            CGRect(x: 2120, y: -93, width: 1200, height: 1000)
        ),
    ])
    func centerKeepsOrReduces(_ visible: CGRect, _ size: CGSize, _ expected: CGRect) {
        #expect(ZoneFrame.compute(.center, in: visible, margin: 8, windowSize: size) == expected)
    }

    @Test(arguments: [
        // Screen on the left, on the right, above.
        (CGRect(x: -1920, y: 25, width: 1920, height: 1055), 8, CGRect(x: -1912, y: 33, width: 948, height: 1039)),
        (CGRect(x: 1440, y: -200, width: 1920, height: 1055), 8, CGRect(x: 1448, y: -192, width: 948, height: 1039)),
        (CGRect(x: 100, y: -1055, width: 1920, height: 1055), 8, CGRect(x: 108, y: -1047, width: 948, height: 1039)),
        // Dock on the left, then hidden.
        (CGRect(x: 80, y: 25, width: 1360, height: 875), 8, CGRect(x: 88, y: 33, width: 668, height: 859)),
        (CGRect(x: 0, y: 25, width: 1440, height: 875), 8, CGRect(x: 8, y: 33, width: 708, height: 859)),
        // Where macOS 27.0.1 put a window tiled on the left of a 3440 × 1440 screen above the main one.
        (CGRect(x: -214, y: -1410, width: 3440, height: 1410), 0, CGRect(x: -214, y: -1410, width: 1720, height: 1410)),
    ])
    func otherScreens(_ visible: CGRect, _ margin: CGFloat, _ expected: CGRect) {
        #expect(frame(.left, in: visible, margin: margin) == expected)
    }

    @Test func roundsToPoints() {
        let visible = CGRect(x: 0, y: 0, width: 1441, height: 875)
        #expect(frame(.left, in: visible, margin: 8) == CGRect(x: 8, y: 8, width: 709, height: 859))
        #expect(frame(.right, in: visible, margin: 8) == CGRect(x: 725, y: 8, width: 708, height: 859))
    }
}
