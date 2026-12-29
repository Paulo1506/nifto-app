// SPDX-License-Identifier: GPL-3.0-or-later

import ApplicationServices
import NiftoCore
import Testing

@testable import Nifto

@MainActor
@Suite("Window restore")
struct WindowRestoreTests {
    private static let main = ScreenFrames(
        frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 30, width: 1000, height: 770))
    private static let right = ScreenFrames(
        frame: CGRect(x: 1000, y: 0, width: 2000, height: 1600),
        visible: CGRect(x: 1000, y: 60, width: 2000, height: 1540))
    private static let above = ScreenFrames(
        frame: CGRect(x: -200, y: -1400, width: 3000, height: 1400),
        visible: CGRect(x: -200, y: -1370, width: 3000, height: 1370))
    private static let start = CGRect(x: 100, y: 100, width: 300, height: 200)

    private let access = FakeWindowAccess(frame: start)
    private let placer: WindowPlacer

    init() {
        placer = WindowPlacer(access: access, screens: { [Self.main] }, pause: access.pause)
    }

    @Test func givesTheUsersFrameBackAfterSeveralPlacements() {
        _ = placer.placeFront(in: .left, margin: 8)
        _ = placer.placeFront(in: .centerThird, margin: 8)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func movedByHandStillRestores() {
        _ = placer.placeFront(in: .left, margin: 0)
        access.frame.origin = CGPoint(x: 300, y: 300)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func movedByHandThenPlacedAgainRestoresTheNewFrame() {
        _ = placer.placeFront(in: .left, margin: 0)
        let moved = CGRect(x: 300, y: 300, width: 400, height: 250)
        access.frame = moved
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == moved)
    }

    @Test func oneLevel() {
        _ = placer.placeFront(in: .left, margin: 0)
        #expect(placer.restoreFront() == .placed)
        let writes = access.writes.count
        #expect(placer.restoreFront() == .notPlaceable)
        #expect(access.writes.count == writes)
    }

    @Test func cycleAgain() {
        for zone in [WindowZone.left, .right] {
            _ = placer.placeFront(in: zone, margin: 0)
            #expect(placer.restoreFront() == .placed)
            #expect(access.frame == Self.start)
        }
    }

    @Test(arguments: [WindowAccessError.appNotAnswering, .failed])
    func failedRestoreKeepsFrame(_ error: WindowAccessError) {
        _ = placer.placeFront(in: .left, margin: 0)
        access.errors = [.setPosition: error]
        #expect(placer.restoreFront() != .placed)
        access.errors = [:]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func failedRestoreThenPlacedAgainKeepsTheUsersFrame() {
        _ = placer.placeFront(in: .left, margin: 0)
        access.errors = [.setPosition: .appNotAnswering]
        access.frame.origin = CGPoint(x: 0, y: 40)
        #expect(placer.restoreFront() == .appNotAnswering)
        #expect(access.frame.size == Self.start.size)
        access.errors = [:]
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func aRefusedRestoreDoesNotHideTheNextMoveByHand() {
        _ = placer.placeFront(in: .left, margin: 0)
        access.errors = [.setPosition: .failed, .setSize: .failed]
        #expect(placer.restoreFront() == .notPlaceable)
        access.errors = [:]
        let moved = CGRect(x: 300, y: 300, width: 400, height: 250)
        access.frame = moved
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == moved)
    }

    @Test func aHalfRestoreDoesNotHideTheNextMoveByHand() {
        _ = placer.placeFront(in: .right, margin: 0)
        access.errors = [.setPosition: .failed]
        #expect(placer.restoreFront() == .notPlaceable)
        #expect(access.frame.size == Self.start.size)
        access.errors = [:]
        let moved = CGRect(x: 300, y: 300, width: 400, height: 250)
        access.frame = moved
        _ = placer.placeFront(in: .left, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == moved)
    }

    @Test func aSlowAppThatMovesAfterItsTimeOutIsKept() {
        access.errors = [.setSize: .appNotAnswering]
        access.resizesDespiteItsError = true
        #expect(placer.placeFront(in: .left, margin: 0) == .appNotAnswering)
        #expect(access.frame.size == CGSize(width: 500, height: 770))
        access.errors = [:]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func movedDespiteAnErrorIsKept() {
        access.canResize = false
        access.errors = [.setPosition: .failed]
        access.movesDespiteItsError = true
        #expect(placer.placeFront(in: .left, margin: 0) == .placed)
        access.errors = [:]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func refusedPlacementKeepsNothing() {
        _ = placer.placeFront(in: .left, margin: 0)
        _ = placer.restoreFront()
        access.errors = [.setPosition: .noPermission, .setSize: .noPermission]
        #expect(placer.placeFront(in: .left, margin: 0) == .noPermission)
        access.errors = [:]
        #expect(placer.restoreFront() == .notPlaceable)
    }

    @Test func alreadyInPlaceKeepsNothing() {
        access.frame = CGRect(x: 0, y: 30, width: 500, height: 770)
        #expect(placer.placeFront(in: .left, margin: 0) == .placed)
        #expect(placer.restoreFront() == .notPlaceable)
    }

    @Test(arguments: [
        (WindowAccessError.appNotAnswering, PlaceOutcome.appNotAnswering), (.noPermission, .noPermission),
        (.failed, .notPlaceable),
    ])
    func halfMovedIsKept(_ error: WindowAccessError, _ outcome: PlaceOutcome) {
        access.errors = [.setPosition: error]
        #expect(placer.placeFront(in: .left, margin: 0) == outcome)
        #expect(access.frame.size == CGSize(width: 500, height: 770))
        access.errors = [:]
        #expect(placer.placeFront(in: .right, margin: 0) == .placed)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
    }

    @Test func placerRecordsBeforeEveryMove() {
        let asked = CGRect(x: 20, y: 40, width: 500, height: 300)
        #expect(placer.place(FakeWindowAccess.window, at: asked) == .placed)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == Self.start)
        #expect(placer.restoreFront() == .notPlaceable)
    }

    @Test func anotherWindowHasNothingToRestore() {
        _ = placer.placeFront(in: .left, margin: 0)
        access.number = 2
        #expect(placer.restoreFront() == .notPlaceable)
        access.number = 1
        #expect(placer.restoreFront() == .placed)
    }

    @Test(arguments: [
        (CGRect(x: 1200, y: 500, width: 400, height: 300), CGRect(x: 600, y: 500, width: 400, height: 300)),
        (CGRect(x: 1000, y: 60, width: 2000, height: 1540), CGRect(x: 0, y: 30, width: 1000, height: 770)),
    ])
    func unpluggedScreenGoesToMain(_ kept: CGRect, _ expected: CGRect) {
        let access = FakeWindowAccess(frame: kept)
        var screens = [Self.main, Self.right]
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.moveFront(toNextScreen: true)
        screens = [Self.main]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == expected)
    }

    /// The laptop takes the place of the main screen: the old frames still touch it.
    @Test(arguments: [
        (CGRect(x: 100, y: 100, width: 2000, height: 1200), CGRect(x: 0, y: 30, width: 1000, height: 770)),
        (CGRect(x: 900, y: 100, width: 400, height: 300), CGRect(x: 600, y: 100, width: 400, height: 300)),
    ])
    func unpluggedMainScreenIsNoticed(_ kept: CGRect, _ expected: CGRect) {
        let access = FakeWindowAccess(frame: kept)
        let large = CGRect(x: 0, y: 0, width: 3440, height: 1440)
        let laptop = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        var screens = [large, laptop].map { ScreenFrames(frame: $0, visible: $0) }
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.placeFront(in: .left, margin: 0)
        screens = [Self.main]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == expected)
    }

    @Test(arguments: [
        (CGRect(x: 900, y: 100, width: 500, height: 300), CGRect(x: 1000, y: 100, width: 500, height: 300)),
        (CGRect(x: 700, y: 100, width: 500, height: 300), CGRect(x: 500, y: 100, width: 500, height: 300)),
        (CGRect(x: 800, y: 40, width: 2200, height: 1560), CGRect(x: 1000, y: 60, width: 2000, height: 1540)),
    ])
    func aWindowAcrossTwoScreensComesBackWholeOnTheOneOfItsTitleBar(_ start: CGRect, _ expected: CGRect) {
        let access = FakeWindowAccess(frame: start)
        let placer = WindowPlacer(access: access, screens: { [Self.main, Self.right] }, pause: access.pause)
        _ = placer.placeFront(in: .topLeft, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == expected)
    }

    /// Most of the window is on `main`, below, and its title bar on `above`.
    @Test func theScreenOfTheTitleBarWinsOverTheLargestPart() {
        let access = FakeWindowAccess(frame: CGRect(x: 100, y: -200, width: 600, height: 900))
        let placer = WindowPlacer(access: access, screens: { [Self.main, Self.above] }, pause: access.pause)
        _ = placer.placeFront(in: .right, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == CGRect(x: 100, y: -900, width: 600, height: 900))
    }

    @Test(arguments: [
        (true, CGRect(x: 400, y: 30, width: 600, height: 770)),
        (false, CGRect(x: 600, y: -900, width: 600, height: 900)),
    ])
    func acrossTwoScreensThenUnplugged(_ isTitleBarScreenGone: Bool, _ expected: CGRect) {
        let access = FakeWindowAccess(frame: CGRect(x: 600, y: -200, width: 600, height: 900))
        var screens = [Self.main, Self.above, Self.right]
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.placeFront(in: .right, margin: 0)
        screens.remove(at: isTitleBarScreenGone ? 1 : 2)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == expected)
    }

    @Test(arguments: [
        // Its title bar is out of every screen.
        CGRect(x: 1200, y: -50, width: 400, height: 300),
        // It only touches the edge of the second one.
        CGRect(x: 700, y: 700, width: 300, height: 200),
    ])
    func hangingOffOneScreenOnlyComesBackExactly(_ kept: CGRect) {
        let access = FakeWindowAccess(frame: kept)
        let placer = WindowPlacer(access: access, screens: { [Self.main, Self.right] }, pause: access.pause)
        _ = placer.placeFront(in: .left, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == kept)
    }

    @Test func theOtherScreenUnpluggedLeavesTheWindowWhole() {
        let access = FakeWindowAccess(frame: CGRect(x: 700, y: 100, width: 500, height: 300))
        var screens = [Self.main, Self.right]
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.placeFront(in: .left, margin: 0)
        screens = [Self.main]
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == CGRect(x: 500, y: 100, width: 500, height: 300))
    }

    /// Every set of screens before and after: a window left or put back across two screens is always whole.
    @Test func wholeWhateverIsPluggedOrUnplugged() {
        let all = [Self.main, Self.right, Self.above]
        let sets = (1..<8).map { bits in all.indices.filter { bits >> $0 & 1 == 1 }.map { all[$0] } }
        let starts = [-300, 100, 700, 900].flatMap { x in
            [-300, -100, 40, 700].map { CGRect(x: x, y: $0, width: 500, height: 400) }
        }
        for before in sets {
            for after in sets {
                for start in starts where before.contains(where: { $0.frame.intersects(start) }) {
                    let access = FakeWindowAccess(frame: start)
                    var screens = before
                    let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
                    _ = placer.placeFront(in: .fill, margin: 8)
                    screens = after
                    #expect(placer.restoreFront() == .placed)
                    let touched = before.filter { $0.frame.intersects(start) }
                    let isExact = touched.count == 1 && access.frame == start
                    let isAcrossNow = after.count { $0.frame.intersects(access.frame) } > 1
                    let isWhole = after.contains { $0.visible.contains(access.frame) }
                    #expect(isWhole || (isExact && !isAcrossNow), "\(start) \(access.frame)")
                }
            }
        }
    }

    @Test func aScreenPluggedInSinceCountsToo() {
        let access = FakeWindowAccess(frame: CGRect(x: 800, y: 100, width: 400, height: 300))
        var screens = [Self.main]
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.placeFront(in: .left, margin: 0)
        screens.append(Self.right)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == CGRect(x: 600, y: 100, width: 400, height: 300))
    }

    @Test func nextScreenThenPlacedRestoresTheUsersFrame() {
        let kept = CGRect(x: -200, y: 100, width: 500, height: 300)
        let access = FakeWindowAccess(frame: kept)
        let screens = [Self.main, Self.right]
        let placer = WindowPlacer(access: access, screens: { screens }, pause: access.pause)
        _ = placer.moveFront(toNextScreen: true)
        #expect(screens.count { $0.frame.intersects(access.frame) } == 1)
        _ = placer.placeFront(in: .left, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == kept)
    }

    @Test func aWindowHalfOffItsScreenGoesBackThere() {
        let kept = CGRect(x: 900, y: 700, width: 300, height: 200)
        access.frame = kept
        _ = placer.placeFront(in: .left, margin: 0)
        #expect(placer.restoreFront() == .placed)
        #expect(access.frame == kept)
    }

    @Test func aSheetInFrontIsLeftAlone() {
        _ = placer.placeFront(in: .left, margin: 0)
        let writes = access.writes.count
        access.kind = .sheet
        #expect(placer.restoreFront() == .notPlaceable)
        #expect(access.writes.count == writes)
    }

    // MARK: Identity

    @Test func theNumberOfTheSystemIsUsed() {
        let identity = WindowIdentity { _ in 42 }
        #expect(identity.number(of: AXUIElementCreateApplication(1)) == 42)
    }

    @Test func withoutANumberEqualElementsAreTheSameWindow() {
        let identity = WindowIdentity { _ in nil }
        let first = identity.number(of: AXUIElementCreateApplication(1))
        let second = identity.number(of: AXUIElementCreateApplication(2))
        #expect(first != second)
        #expect(identity.number(of: AXUIElementCreateApplication(1)) == first)
    }
}
