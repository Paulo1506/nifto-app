// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import NiftoCore
import Testing

@testable import Nifto

@MainActor
@Suite("WindowPlacer, a size refused")
struct WindowPlacerSizeTests {
    private static let screen = ScreenFrames(
        frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 30, width: 1000, height: 770))

    private static let below = ScreenFrames(
        frame: CGRect(x: 0, y: 800, width: 1000, height: 800), visible: CGRect(x: 0, y: 830, width: 1000, height: 770))

    private func placer(_ access: FakeWindowAccess, screens: [ScreenFrames] = [screen]) -> WindowPlacer {
        WindowPlacer(access: access, screens: { screens }, pause: access.pause)
    }

    @Test(arguments: [
        (WindowZone.left, CGPoint(x: 0, y: 30)), (.right, CGPoint(x: 800, y: 30)),
        (.bottomRight, CGPoint(x: 800, y: 700)), (.centerThird, CGPoint(x: 400, y: 30)),
        (.rightTwoThirds, CGPoint(x: 800, y: 30)),
    ])
    func aSmallerWindowGoesToTheEdgeOfItsZone(_ zone: WindowZone, _ origin: CGPoint) {
        let access = FakeWindowAccess(frame: CGRect(x: 100, y: 100, width: 200, height: 100))
        access.maximumSize = CGSize(width: 200, height: 100)
        let placer = placer(access)
        #expect(placer.placeFront(in: zone, margin: 0) == .placed)
        #expect(access.frame.origin == origin)

        let positions = access.positionWrites
        #expect(placer.placeFront(in: zone, margin: 0) == .placed)
        #expect(access.positionWrites == positions)
    }

    @Test func aFixedSizeWindowGoesToTheEdgeOfItsZone() {
        let access = FakeWindowAccess()
        access.canResize = false
        #expect(placer(access).placeFront(in: .right, margin: 0) == .placed)
        #expect(access.writes == [.position(700, 30)])
    }

    @Test func aWindowThatGrowsLateFillsItsZone() {
        let access = FakeWindowAccess()
        access.cutSize = CGSize(width: 300, height: 200)
        access.pausesBeforeFullSize = 3
        #expect(placer(access).placeFront(in: .right, margin: 0) == .placed)
        #expect(access.frame == CGRect(x: 500, y: 30, width: 500, height: 770))
    }

    @Test func aWindowAsTallAsTheScreenGetsItsMargin() {
        let access = FakeWindowAccess(frame: Self.screen.visible)
        access.screenBelow = 800
        let placer = placer(access, screens: [Self.screen, Self.below])
        #expect(placer.placeFront(in: .left, margin: 8) == .placed)
        #expect(access.frame == CGRect(x: 8, y: 38, width: 488, height: 754))

        let writes = access.writes.count
        #expect(placer.placeFront(in: .left, margin: 8) == .placed)
        #expect(access.writes.count == writes)
    }

    @Test(arguments: [WindowZone.fill, .left, .bottom, .bottomRight], [(8, 9), (8, 12), (12, 8), (8, 0)])
    func aNewMarginIsAppliedAboveAnotherScreen(_ zone: WindowZone, _ margins: (old: CGFloat, new: CGFloat)) {
        let access = FakeWindowAccess()
        access.screenBelow = 800
        let placer = placer(access, screens: [Self.screen, Self.below])
        _ = placer.placeFront(in: zone, margin: margins.old)
        #expect(placer.placeFront(in: zone, margin: margins.new) == .placed)
        let expected = ZoneFrame.compute(
            zone, in: Self.screen.visible, margin: margins.new, windowSize: .zero)
        #expect(access.frame == expected)

        let writes = access.writes.count
        #expect(placer.placeFront(in: zone, margin: margins.new) == .placed)
        #expect(access.writes.count == writes)
    }

    @Test func aWindowThatStopsAtTheRightEdgeFillsItsZone() {
        let access = FakeWindowAccess(frame: CGRect(x: 700, y: 100, width: 250, height: 200))
        access.rightEdge = 1000
        #expect(placer(access).placeFront(in: .right, margin: 0) == .placed)
        #expect(access.frame == CGRect(x: 500, y: 30, width: 500, height: 770))
    }

    @Test(arguments: [WindowZone.right, .bottom, .bottomRight, .fill], [0, 8])
    func aWindowInTheCornerOfItsScreenFillsItsZone(_ zone: WindowZone, _ margin: CGFloat) {
        let access = FakeWindowAccess(frame: CGRect(x: 700, y: 600, width: 300, height: 200))
        access.screenBelow = 800
        access.rightEdge = 1000
        let placer = placer(access, screens: [Self.screen, Self.below])
        #expect(placer.placeFront(in: zone, margin: margin) == .placed)
        #expect(
            access.frame
                == ZoneFrame.compute(zone, in: Self.screen.visible, margin: margin, windowSize: .zero))
    }

    @Test func aWideWindowAtTheBottomGrowsToItsZone() {
        let access = FakeWindowAccess(frame: CGRect(x: 0, y: 600, width: 1000, height: 200))
        access.screenBelow = 800
        #expect(placer(access, screens: [Self.screen, Self.below]).placeFront(in: .bottom, margin: 0) == .placed)
        #expect(access.frame == CGRect(x: 0, y: 415, width: 1000, height: 385))
    }

    @Test func aFixedSizeWindowInTheCornerStaysThere() {
        let access = FakeWindowAccess(frame: CGRect(x: 700, y: 600, width: 300, height: 200))
        access.canResize = false
        #expect(placer(access).placeFront(in: .bottomRight, margin: 0) == .placed)
        #expect(access.writes.isEmpty)
    }

    @Test func aWindowThatRefusesItsHeightIsNotCutAtEachPress() {
        let access = FakeWindowAccess()
        access.minimumSize = CGSize(width: 0, height: 390)
        let placer = placer(access, screens: [Self.screen, Self.below])
        _ = placer.placeFront(in: .bottom, margin: 0)
        #expect(access.writes.count { $0 == .size(1000, 345) } == 1)
        _ = placer.placeFront(in: .bottom, margin: 0)
        #expect(access.writes.count { $0 == .size(1000, 345) } == 1)
    }

    @Test func aWindowThatRefusesItsHeightIsNotCutWithoutAScreenBelow() {
        let access = FakeWindowAccess()
        access.minimumSize = CGSize(width: 0, height: 390)
        _ = placer(access).placeFront(in: .bottom, margin: 0)
        #expect(!access.writes.contains(.size(1000, 345)))
    }

    @Test func aRefusalIsForgottenOnceTheWindowHasMoved() {
        let access = FakeWindowAccess()
        access.maximumSize = CGSize(width: 300, height: 200)
        access.rightEdge = 1000
        let placer = placer(access)
        _ = placer.placeFront(in: .right, margin: 0)
        access.maximumSize = CGSize(width: 1000, height: 800)
        access.frame.origin.y += 100
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(access.frame == CGRect(x: 500, y: 30, width: 500, height: 770))
    }

    @Test func aRefusalInOneZoneDoesNotCountForAnother() {
        let access = FakeWindowAccess()
        access.screenBelow = 800
        access.rightEdge = 1000
        access.minimumSize = CGSize(width: 0, height: 770)
        access.maximumSize = CGSize(width: 700, height: 800)
        let placer = placer(access, screens: [Self.screen, Self.below])
        _ = placer.placeFront(in: .topRight, margin: 0)
        #expect(access.frame == CGRect(x: 500, y: 30, width: 500, height: 770))
        _ = placer.placeFront(in: .rightTwoThirds, margin: 0)
        #expect(access.frame == CGRect(x: 333, y: 30, width: 667, height: 770))
    }

    @Test func aRefusalByOneWindowDoesNotCountForAnother() {
        let access = FakeWindowAccess()
        access.rightEdge = 1000
        access.maximumSize = CGSize(width: 300, height: 200)
        let placer = placer(access)
        _ = placer.placeFront(in: .right, margin: 0)
        access.number = 2
        access.maximumSize = CGSize(width: 1000, height: 800)
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(access.frame == CGRect(x: 500, y: 30, width: 500, height: 770))
    }

    @Test func everyZoneCanFollowEveryOtherAboveAnotherScreen() {
        let access = FakeWindowAccess()
        access.screenBelow = 800
        access.rightEdge = 1000
        let placer = placer(access, screens: [Self.screen, Self.below])
        let places = WindowZone.allCases.filter { $0 != .center }
            .flatMap { zone in [0, 8, 9, 40].map { (zone: zone, margin: CGFloat($0)) } }
        for first in places {
            for next in places {
                _ = placer.placeFront(in: first.zone, margin: first.margin)
                _ = placer.placeFront(in: next.zone, margin: next.margin)
                let expected = ZoneFrame.compute(
                    next.zone, in: Self.screen.visible, margin: next.margin, windowSize: .zero)
                #expect(access.frame == expected, "\(next) after \(first)")
            }
        }
    }

    @Test(arguments: 1...10)
    func aLateWindowIsNotLeftTooShort(_ readsBeforeNewSize: Int) throws {
        let access = FakeWindowAccess(frame: Self.screen.visible)
        access.readsBeforeNewSize = readsBeforeNewSize
        #expect(placer(access).placeFront(in: .left, margin: 8) == .placed)
        for _ in 0..<readsBeforeNewSize { _ = try access.frame(of: FakeWindowAccess.window) }
        #expect(access.frame.size == CGSize(width: 488, height: 754))
    }

    @Test func aSmallerWindowMovedDespiteAnErrorIsPlaced() {
        let access = FakeWindowAccess()
        access.canResize = false
        access.errors = [.setPosition: .failed]
        access.movesDespiteItsError = true
        #expect(placer(access).placeFront(in: .right, margin: 0) == .placed)
    }

    @Test func aWindowTooLargeAndShiftedByItsNewSizeIsPutBack() {
        let access = FakeWindowAccess(frame: CGRect(x: 0, y: 30, width: 300, height: 200))
        access.minimumSize = CGSize(width: 700, height: 0)
        access.ignoredSizeWrites = 1
        access.shiftOnResize = 5
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.frame.origin == CGPoint(x: 0, y: 30))
    }

    @Test func aWindowTooTallForItsZoneIsNotCutTwice() {
        let access = FakeWindowAccess()
        access.minimumSize = CGSize(width: 0, height: 600)
        let placer = placer(access, screens: [Self.screen, Self.below])
        #expect(placer.placeFront(in: .topLeft, margin: 0) == .placed)
        #expect(!access.writes.contains(.size(500, 345)))
    }

    @Test func aWindowThatCannotGrowStaysInView() {
        let laptop = ScreenFrames(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 33, width: 1512, height: 949))
        let above = ScreenFrames(
            frame: CGRect(x: -964, y: -1440, width: 3440, height: 1440),
            visible: CGRect(x: -964, y: -1410, width: 3440, height: 1410))
        let access = FakeWindowAccess(frame: CGRect(x: -400, y: 150, width: 715, height: 600))
        access.canResize = false
        let placer = WindowPlacer(access: access, screens: { [laptop, above] }, pause: access.pause)
        #expect(placer.moveFront(toNextScreen: true) == .placed)
        #expect(access.frame.minX == -964)
        #expect(access.frame.size == CGSize(width: 715, height: 600))
    }
}
