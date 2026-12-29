// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import NiftoCore
import Testing

@testable import Nifto

@MainActor
@Suite("WindowPlacer")
struct WindowPlacerTests {
    private static let main = ScreenFrames(
        frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 30, width: 1000, height: 770))
    private static let right = ScreenFrames(
        frame: CGRect(x: 1000, y: 0, width: 2000, height: 1600),
        visible: CGRect(x: 1000, y: 60, width: 2000, height: 1540))
    private static let mainWithDock = ScreenFrames(
        frame: main.frame, visible: CGRect(x: 0, y: 30, width: 900, height: 770))
    private static let rightWithDock = ScreenFrames(
        frame: right.frame, visible: CGRect(x: 1080, y: 60, width: 1920, height: 1540))

    private func placer(_ access: FakeWindowAccess, screens: [ScreenFrames] = [main]) -> WindowPlacer {
        WindowPlacer(access: access, screens: { screens }, pause: access.pause)
    }

    // MARK: Where

    @Test func placesOnMostScreen() {
        let access = FakeWindowAccess(frame: CGRect(x: 900, y: 100, width: 300, height: 200))
        #expect(placer(access, screens: [Self.main, Self.right]).placeFront(in: .left, margin: 10) == .placed)
        #expect(access.frame == CGRect(x: 1010, y: 70, width: 985, height: 1520))
    }

    /// Most of the window is on the main screen, but under its Dock.
    @Test func theDockDoesNotChangeTheScreen() {
        let start = CGRect(x: 880, y: 100, width: 210, height: 200)
        let placed = FakeWindowAccess(frame: start)
        let moved = FakeWindowAccess(frame: start)
        _ = placer(placed, screens: [Self.mainWithDock, Self.right]).placeFront(in: .fill, margin: 0)
        _ = placer(moved, screens: [Self.mainWithDock, Self.right]).moveFront(toNextScreen: true)
        #expect(placed.frame == Self.mainWithDock.visible)
        #expect(moved.frame.midX > 1000)
    }

    @Test func aWindowOutsideEveryScreenGoesToTheFirst() {
        let access = FakeWindowAccess(frame: CGRect(x: -900, y: 100, width: 300, height: 200))
        #expect(placer(access, screens: [Self.main, Self.right]).placeFront(in: .fill, margin: 0) == .placed)
        #expect(access.frame == Self.main.visible)
    }

    @Test func screensAreReadAtEachPress() {
        let access = FakeWindowAccess()
        var screens = [Self.main]
        let placer = WindowPlacer(access: access, screens: { screens })
        _ = placer.placeFront(in: .fill, margin: 0)
        screens = [Self.right]
        _ = placer.placeFront(in: .fill, margin: 0)
        #expect(access.frame == Self.right.visible)
    }

    @Test(arguments: [true, false])
    func nextScreen(_ toNext: Bool) {
        let access = FakeWindowAccess(frame: CGRect(x: 250, y: 30, width: 500, height: 385))
        #expect(placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: toNext) == .placed)
        #expect(access.frame == CGRect(x: 1500, y: 60, width: 1000, height: 770))
    }

    @Test func nextAndPreviousScreensDiffer() {
        let left = ScreenFrames(
            frame: CGRect(x: -1000, y: 0, width: 1000, height: 800),
            visible: CGRect(x: -1000, y: 30, width: 1000, height: 770))
        let start = CGRect(x: 100, y: 130, width: 300, height: 200)
        let next = FakeWindowAccess(frame: start)
        let previous = FakeWindowAccess(frame: start)
        _ = placer(next, screens: [Self.main, Self.right, left]).moveFront(toNextScreen: true)
        _ = placer(previous, screens: [Self.main, Self.right, left]).moveFront(toNextScreen: false)
        #expect(next.frame.minX == 1200)
        #expect(previous.frame.minX == -900)
    }

    @Test(arguments: [
        // Off the left of `main`: (600, 200, 1000, 600) would reach back to it.
        (CGRect(x: -200, y: 100, width: 500, height: 300), CGRect(x: 1000, y: 200, width: 1000, height: 600)),
        // Off the bottom: no other screen there, the place is kept.
        (CGRect(x: 250, y: 600, width: 500, height: 300), CGRect(x: 1500, y: 1200, width: 1000, height: 600)),
    ])
    func aWindowOffItsScreenIsNeverPutAcrossTwo(_ start: CGRect, _ expected: CGRect) {
        let access = FakeWindowAccess(frame: start)
        #expect(placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: true) == .placed)
        #expect(access.frame == expected)
    }

    /// Only the part under the Dock is on the screen: the same place on the other one is out of it.
    @Test func aWindowUnderTheDockStillChangesScreen() {
        let dockOnTheLeft = ScreenFrames(
            frame: Self.main.frame, visible: CGRect(x: 80, y: 30, width: 920, height: 770))
        let access = FakeWindowAccess(frame: CGRect(x: -440, y: 100, width: 500, height: 400))
        #expect(placer(access, screens: [dockOnTheLeft, Self.right]).moveFront(toNextScreen: true) == .placed)
        #expect(access.frame == CGRect(x: 1000, y: 200, width: 1087, height: 800))
    }

    @Test func movesFromTheScreenTheWindowIsOn() {
        let access = FakeWindowAccess(frame: CGRect(x: 1500, y: 60, width: 1000, height: 770))
        _ = placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: true)
        #expect(access.frame == CGRect(x: 250, y: 30, width: 500, height: 385))
    }

    @Test func centerKeepsTheSize() {
        let access = FakeWindowAccess()
        _ = placer(access).placeFront(in: .center, margin: 0)
        #expect(access.frame == CGRect(x: 350, y: 315, width: 300, height: 200))
    }

    @Test func oneScreenHasNoNext() {
        let access = FakeWindowAccess()
        #expect(placer(access).moveFront(toNextScreen: true) == .notPlaceable)
        #expect(access.writes.isEmpty)
    }

    @Test func placesAGivenWindow() {
        let access = FakeWindowAccess()
        let frame = CGRect(x: 20, y: 40, width: 500, height: 300)
        #expect(placer(access).place(FakeWindowAccess.window, at: frame) == .placed)
        #expect(access.frame == frame)
    }

    // MARK: Windows left alone

    @Test(arguments: [WindowKind.sheet, .fullScreen, .minimized, .notWindow])
    func refusesSpecialWindows(_ kind: WindowKind) {
        let access = FakeWindowAccess()
        access.kind = kind
        #expect(placer(access).placeFront(in: .left, margin: 0) == .notPlaceable)
        #expect(placer(access).place(FakeWindowAccess.window, at: Self.main.visible) == .notPlaceable)
        #expect(access.writes.isEmpty)
    }

    @Test func noWindow() {
        let access = FakeWindowAccess()
        access.hasWindow = false
        #expect(placer(access).placeFront(in: .left, margin: 0) == .noWindow)
        #expect(access.writes.isEmpty)
    }

    @Test func ignoresAWindowOnAnotherSpace() {
        let access = FakeWindowAccess()
        access.isOnShownSpace = false
        #expect(placer(access).placeFront(in: .left, margin: 0) == .noWindow)
        #expect(placer(access).place(FakeWindowAccess.window, at: Self.main.visible) == .noWindow)
        #expect(access.writes.isEmpty)
    }

    // MARK: Writing

    @Test func writesInOrder() {
        let access = FakeWindowAccess()
        access.ignoredSizeWrites = 1
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.writes == [.size(500, 770), .position(0, 30), .size(500, 770)])
    }

    @Test func writesOnlyWhatChanges() {
        let access = FakeWindowAccess()
        _ = placer(access).placeFront(in: .left, margin: 0)
        #expect(access.writes == [.size(500, 770), .position(0, 30)])
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.writes.count == 2)
    }

    @Test func positionOnlyWhenFixedSize() {
        let access = FakeWindowAccess()
        access.canResize = false
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.writes == [.position(0, 30)])
    }

    @Test(arguments: [
        (CGSize(width: 700, height: 0), CGPoint(x: 300, y: 415)),
        (CGSize(width: 0, height: 600), CGPoint(x: 500, y: 200)),
    ])
    func keepsInsideAfterReadBack(_ minimumSize: CGSize, _ expected: CGPoint) {
        let access = FakeWindowAccess()
        access.minimumSize = minimumSize
        #expect(placer(access).placeFront(in: .bottomRight, margin: 0) == .placed)
        #expect(access.frame.origin == expected)
    }

    @Test func keepsInsideTheVisiblePartOfTheScreenAskedFor() {
        let access = FakeWindowAccess()
        access.minimumSize = CGSize(width: 1950, height: 1000)
        let frame = CGRect(x: 1080, y: 830, width: 960, height: 770)
        #expect(
            placer(access, screens: [Self.main, Self.rightWithDock]).place(FakeWindowAccess.window, at: frame)
                == .placed)
        #expect(access.frame.origin == CGPoint(x: 1080, y: 600))
    }

    // MARK: A larger screen

    @Test(arguments: [CGSize(width: 1000, height: 5000), CGSize(width: 5000, height: 800)])
    func writesTheSizeAgainOnALargerScreen(_ cutSize: CGSize) {
        let access = FakeWindowAccess(frame: Self.main.visible)
        access.cutSize = cutSize
        access.pausesBeforeFullSize = 3
        #expect(placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: true) == .placed)
        #expect(access.frame == Self.right.visible)
        #expect(access.pauses == 3)
    }

    @Test func stopsWaitingForTheSize() {
        let access = FakeWindowAccess(frame: Self.main.visible)
        access.cutSize = CGSize(width: 1000, height: 800)
        access.pausesBeforeFullSize = .max
        #expect(placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: true) == .placed)
        #expect(access.frame.origin == Self.right.visible.origin)
        #expect(access.pauses == 5)
    }

    @Test func noPauseOnTheSameScreen() {
        let access = FakeWindowAccess()
        access.cutSize = CGSize(width: 400, height: 400)
        access.pausesBeforeFullSize = .max
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.pauses == 0)
    }

    @Test(arguments: [true, false])
    func noPauseOnAnotherScreenWhenNothingIsToGrow(_ canResize: Bool) {
        let access = FakeWindowAccess()
        access.canResize = canResize
        #expect(placer(access, screens: [Self.main, Self.right]).moveFront(toNextScreen: true) == .placed)
        #expect(access.pauses == 0)
    }

    @Test func aFrameTakenAsAskedIsNotMovedInside() {
        let access = FakeWindowAccess()
        let frame = CGRect(x: 900, y: 100, width: 300, height: 200)
        _ = placer(access).place(FakeWindowAccess.window, at: frame)
        #expect(access.frame == frame)
    }

    // MARK: Failures

    @Test(
        arguments: FakeWindowAccess.Operation.allCases,
        [(WindowAccessError.noPermission, PlaceOutcome.noPermission), (.appNotAnswering, .appNotAnswering)])
    func stopsAtTheFirstError(
        _ operation: FakeWindowAccess.Operation, _ expected: (error: WindowAccessError, outcome: PlaceOutcome)
    ) {
        let access = FakeWindowAccess()
        access.errors = [operation: expected.error]
        #expect(placer(access).placeFront(in: .left, margin: 0) == expected.outcome)
        #expect(access.callsAfterError == 0)
    }

    @Test(arguments: [FakeWindowAccess.Operation.frontWindow, .kind, .space, .enhancedUI, .canResize, .frame])
    func aFailedReadStops(_ operation: FakeWindowAccess.Operation) {
        let access = FakeWindowAccess()
        access.errors = [operation: .failed]
        #expect(placer(access).placeFront(in: .left, margin: 0) == .notPlaceable)
        #expect(access.writes.isEmpty)
    }

    /// The last of these reads is the one after the writes.
    @Test(arguments: 0..<6)
    func aFrameThatCannotBeReadStops(_ successes: Int) {
        let access = FakeWindowAccess()
        access.errors = [.frame: .failed]
        access.successesBeforeError = successes
        #expect(placer(access).placeFront(in: .left, margin: 0) == .notPlaceable)
        #expect(access.callsAfterError == 0)
    }

    @Test(arguments: [
        (WindowAccessError.failed, PlaceOutcome.placed), (.noPermission, .noPermission),
        (.appNotAnswering, .appNotAnswering),
    ])
    func errorWhileMovingBackInside(_ error: WindowAccessError, _ expected: PlaceOutcome) {
        let access = FakeWindowAccess()
        access.minimumSize = CGSize(width: 700, height: 0)
        access.errors = [.setPosition: error]
        access.successesBeforeError = 1
        #expect(placer(access).placeFront(in: .bottomRight, margin: 0) == expected)
        #expect(access.positionWrites == 2)
    }

    @Test func refusedSizeStillMoves() {
        let access = FakeWindowAccess()
        access.errors = [.setSize: .failed]
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
        #expect(access.frame == CGRect(x: 0, y: 30, width: 300, height: 200))
    }

    @Test func refusedMoveIsNotPlaced() {
        let access = FakeWindowAccess()
        access.errors = [.setPosition: .failed]
        #expect(placer(access).placeFront(in: .left, margin: 0) == .notPlaceable)
    }

    @Test func anAdjustedPlaceIsPlacedEachTime() {
        let access = FakeWindowAccess()
        access.moveOffset = 3
        for zone in [WindowZone.left, .left, .leftTwoThirds] {
            #expect(placer(access).placeFront(in: zone, margin: 0) == .placed)
            #expect(access.frame.origin == CGPoint(x: 3, y: 30))
        }
    }

    @Test func alreadyInPlaceThenShiftedByItsNewSizeIsPlaced() {
        let access = FakeWindowAccess(frame: CGRect(x: 0, y: 30, width: 300, height: 200))
        access.ignoredSizeWrites = 1
        access.shiftOnResize = 5
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
    }

    @Test func aLateMoveIsNotCorrectedFromTheOldPlace() {
        let access = FakeWindowAccess(frame: CGRect(x: -100, y: 100, width: 300, height: 200))
        access.canResize = false
        access.movesLate = true
        let frame = CGRect(x: 500, y: 200, width: 200, height: 150)
        #expect(placer(access).place(FakeWindowAccess.window, at: frame) == .placed)
        #expect(access.writes.last == .position(500, 200))
    }

    @Test func movedDespiteAnErrorIsPlaced() {
        let access = FakeWindowAccess()
        access.errors = [.setPosition: .failed]
        access.movesDespiteItsError = true
        #expect(placer(access).placeFront(in: .left, margin: 0) == .placed)
    }

    @Test(arguments: [nil, WindowAccessError.failed, .appNotAnswering])
    func enhancedUIIsOffDuringTheWrites(_ error: WindowAccessError?) {
        let access = FakeWindowAccess()
        access.isEnhancedUIOn = true
        access.errors[.setPosition] = error
        _ = placer(access).placeFront(in: .left, margin: 0)
        #expect(access.writes.first == .enhancedUI(false))
        #expect(access.writes.last == .enhancedUI(true))
        #expect(access.writes.count { $0 == .enhancedUI(true) } == 1)
        #expect(access.writes.contains(.position(0, 30)))
    }

    @Test(arguments: [
        (WindowAccessError.failed, PlaceOutcome.placed), (.noPermission, .noPermission),
        (.appNotAnswering, .appNotAnswering),
    ])
    func enhancedUIThatCannotBeTurnedOff(_ error: WindowAccessError, _ expected: PlaceOutcome) {
        let access = FakeWindowAccess()
        access.isEnhancedUIOn = true
        access.enhancedUIWriteError = error
        #expect(placer(access).placeFront(in: .left, margin: 0) == expected)
        #expect(access.writes.contains(.position(0, 30)) == (expected == .placed))
    }
}
