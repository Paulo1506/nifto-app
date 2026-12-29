// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import Testing

@testable import Nifto

@MainActor
@Suite("LiveWindowAccess")
struct LiveWindowAccessTests {
    private static let screen = ScreenFrames(
        frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 30, width: 1000, height: 770))

    @Test func mapsAccessibilityErrors() {
        #expect(WindowAccessError(.apiDisabled) == .noPermission)
        #expect(WindowAccessError(.cannotComplete) == .appNotAnswering)
        #expect(WindowAccessError(.invalidUIElement) == .failed)
    }

    enum StubState {
        case shown, sheet, minimized, fullScreen, onAnotherSpace
    }

    /// Says it is in a state that a window never shown cannot be in.
    private final class StubWindow: NSWindow {
        var stubState = StubState.shown

        override var isSheet: Bool { stubState == .sheet }
        override var isMiniaturized: Bool { stubState == .minimized }
        override var isOnActiveSpace: Bool { stubState != .onAnotherSpace }
        override var styleMask: NSWindow.StyleMask {
            get { stubState == .fullScreen ? super.styleMask.union(.fullScreen) : super.styleMask }
            set { super.styleMask = newValue }
        }
    }

    private func makeWindow(_ style: NSWindow.StyleMask = [.titled, .resizable]) -> StubWindow {
        let window = StubWindow(
            contentRect: CGRect(x: 100, y: 100, width: 400, height: 300), styleMask: style, backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func placesNiftosOwnWindow() {
        let window = makeWindow()
        let frame = CGRect(x: 40, y: 60, width: 500, height: 350)
        #expect(WindowPlacer(screens: { [Self.screen] }).place(.nifto(window), at: frame) == .placed)
        #expect(window.frame.size == frame.size)
        #expect(window.frame.minX == 40)
        #expect(window.frame.maxY == ScreenList.mainHeight - 60)
    }

    @Test(arguments: [
        (StubState.sheet, PlaceOutcome.notPlaceable), (.minimized, .notPlaceable), (.fullScreen, .notPlaceable),
        (.onAnotherSpace, .noWindow),
    ])
    func leavesNiftosOwnWindowAlone(_ state: StubState, _ expected: PlaceOutcome) {
        let window = makeWindow()
        window.stubState = state
        let start = window.frame
        #expect(WindowPlacer(screens: { [Self.screen] }).place(.nifto(window), at: Self.screen.visible) == expected)
        #expect(window.frame == start)
    }

    @Test(arguments: [true, false])
    func niftosOwnWindowKeepsItsMinimumSize(_ ofContent: Bool) throws {
        let window = makeWindow()
        let minimum = CGSize(width: 600, height: 450)
        if ofContent { window.contentMinSize = minimum } else { window.minSize = minimum }
        try LiveWindowAccess().setSize(CGSize(width: 200, height: 150), of: .nifto(window))
        #expect((ofContent ? window.contentLayoutRect.size : window.frame.size) == minimum)
    }

    @Test func numbersNiftosOwnWindows() {
        let access = LiveWindowAccess()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 50, height: 50), styleMask: .titled, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        #expect(window.windowNumber > 0)
        #expect(access.number(of: .nifto(window)) == CGWindowID(window.windowNumber))
        #expect(access.number(of: .nifto(makeWindow())) == kCGNullWindowID)
    }

    @Test func knowsNiftosOwnWindows() throws {
        let access = LiveWindowAccess()
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        #expect(try access.kind(of: .nifto(makeWindow())) == .standard)
        #expect(try access.kind(of: .nifto(panel)) == .notWindow)
        #expect(try access.kind(of: .nifto(makeWindow(.borderless))) == .notWindow)
        #expect(try access.canResize(.nifto(makeWindow())))
        #expect(try !access.canResize(.nifto(makeWindow(.titled))))
    }
}
