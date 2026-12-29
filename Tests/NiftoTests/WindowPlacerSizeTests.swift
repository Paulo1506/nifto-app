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

    private func placer(_ access: FakeWindowAccess) -> WindowPlacer {
        WindowPlacer(access: access, screens: { [Self.screen] }, pause: access.pause)
    }

    @Test(arguments: [
        (WindowZone.left, CGPoint(x: 0, y: 30)), (.right, CGPoint(x: 800, y: 30)),
        (.bottomRight, CGPoint(x: 800, y: 700)), (.centerThird, CGPoint(x: 400, y: 30)),
        (.rightTwoThirds, CGPoint(x: 800, y: 30)),
    ])
    func aSmallerWindowGoesToTheEdgeOfItsZone(_ zone: WindowZone, _ origin: CGPoint) {
        let access = FakeWindowAccess(frame: CGRect(x: 100, y: 100, width: 200, height: 100))
        access.maximumSize = CGSize(width: 200, height: 100)
        #expect(placer(access).placeFront(in: zone, margin: 0) == .placed)
        #expect(access.frame.origin == origin)

        let positions = access.positionWrites
        #expect(placer(access).placeFront(in: zone, margin: 0) == .placed)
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
        access.fullHeight = 755
        #expect(placer(access).placeFront(in: .left, margin: 8) == .placed)
        #expect(access.frame == CGRect(x: 8, y: 38, width: 488, height: 754))

        let writes = access.writes.count
        #expect(placer(access).placeFront(in: .left, margin: 8) == .placed)
        #expect(access.writes.count == writes)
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
        #expect(placer(access).placeFront(in: .topLeft, margin: 0) == .placed)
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
