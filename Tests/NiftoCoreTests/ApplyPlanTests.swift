// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing

@testable import NiftoCore

@Suite("ApplyPlan")
struct ApplyPlanTests {
    private static let notes = "com.apple.Notes"
    private static let safari = "com.apple.Safari"

    /// The usable part of the screen every saved window was on, unless a test says otherwise.
    private static let area = CGRect(x: 0, y: 25, width: 1440, height: 875)
    private static let window = CGRect(x: 360, y: 200, width: 720, height: 350)

    private func saved(
        _ title: String = "", app: String = notes, order: Int = 0, frame: CGRect = window,
        uuid: String? = "A", area: CGRect = area
    ) -> SavedWindow {
        SavedWindow(
            bundleID: app, appName: "App", title: title, frame: frame, screenUUID: uuid, screenFrame: area,
            order: order)
    }

    private func live(
        _ id: Int, _ title: String = "", app: String = notes, isFullScreen: Bool = false
    ) -> LiveWindow {
        LiveWindow(id: id, bundleID: app, title: title, isFullScreen: isFullScreen)
    }

    /// Both apps are installed and running, on the screen of the saved windows, unless a test says otherwise.
    private func steps(
        _ windows: [SavedWindow], opensClosedApps: Bool = true, running: Set<String> = [notes, safari],
        installed: Set<String> = [notes, safari], live: [LiveWindow] = [],
        screens: [LiveScreen] = [LiveScreen(uuid: "A", visibleFrame: area)]
    ) -> [ApplyStep] {
        ApplyPlan.steps(
            for: SavedLayout(name: "Code", windows: windows, opensClosedApps: opensClosedApps),
            running: running, installed: installed, windows: live, screens: screens)
    }

    /// The frame `window` gets on `screens`, its app having one open window.
    private func frame(of window: SavedWindow, on screens: [LiveScreen]) throws -> CGRect {
        let steps = steps([window], live: [live(7)], screens: screens)
        guard case .place(saved: 0, live: 7, let frame) = try #require(steps.first), steps.count == 1 else {
            Issue.record("Not one place step: \(steps)")
            return .null
        }
        return frame
    }

    // MARK: Windows

    @Test func titleBeatsSavedOrder() {
        let steps = steps(
            [saved("Notes", order: 0), saved("Renamed since", order: 1)], live: [live(10, "Ideas"), live(11, "Notes")])
        #expect(
            steps == [
                .place(saved: 1, live: 10, frame: Self.window), .place(saved: 0, live: 11, frame: Self.window),
            ])
    }

    /// The window in front was saved last: its rank counts, not its place in the list.
    @Test func savedOrderPairsRest() {
        let steps = steps(
            [saved("Old A", order: 1), saved("Old B", order: 0)], live: [live(10, "New A"), live(11, "New B")])
        #expect(
            steps == [
                .place(saved: 0, live: 11, frame: Self.window), .place(saved: 1, live: 10, frame: Self.window),
            ])
    }

    /// Two saved windows want the same open one, by title then by order.
    @Test(arguments: ["Notes", "Renamed since"])
    func liveUsedOnce(_ title: String) {
        let steps = steps([saved(title, order: 0), saved(title, order: 1)], live: [live(10, "Notes")])
        #expect(steps == [.skip(saved: 1, reason: .windowNotFound), .place(saved: 0, live: 10, frame: Self.window)])
    }

    /// The titles say nothing here: the front window goes with the front one, whatever the list's order.
    @Test func sameTitlesPairedInOrder() {
        let steps = steps(
            [saved("Untitled", order: 1), saved("Untitled", order: 0)],
            live: [live(10, "Untitled"), live(11, "Untitled")])
        #expect(
            steps == [
                .place(saved: 0, live: 11, frame: Self.window), .place(saved: 1, live: 10, frame: Self.window),
            ])
    }

    /// By title then by order, a window of another app is not taken.
    @Test(arguments: ["Untitled", "Other"])
    func otherAppNotTaken(_ title: String) {
        let steps = steps([saved("Untitled")], live: [live(10, title, app: Self.safari)])
        #expect(steps == [.skip(saved: 0, reason: .windowNotFound)])
    }

    @Test func runningAppWithoutWindow() {
        #expect(steps([saved()]) == [.skip(saved: 0, reason: .windowNotFound)])
    }

    @Test func fullScreenWindowSkipped() {
        #expect(steps([saved()], live: [live(10, isFullScreen: true)]) == [.skip(saved: 0, reason: .fullScreen)])
    }

    // MARK: Screens

    /// The frame of `window` in a usable area of 2560 × 1415: a quarter across, a fifth down.
    private static let scaled = CGRect(x: 640, y: 283, width: 1280, height: 566)

    /// Another screen has the saved size and place: the identifier counts first.
    @Test func sameUUIDOtherResolution() throws {
        let screens = [
            LiveScreen(uuid: "B", visibleFrame: Self.area),
            LiveScreen(uuid: "A", visibleFrame: CGRect(x: 1440, y: -200, width: 2560, height: 1415)),
        ]
        #expect(try frame(of: saved(), on: screens) == Self.scaled.offsetBy(dx: 1440, dy: -200))
    }

    /// On a screen found by its identifier, then by its size, a window partly outside is not brought back.
    @Test(arguments: [
        (
            LiveScreen(uuid: "A", visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415)),
            scaled.offsetBy(dx: -1280, dy: 0)
        ),
        (LiveScreen(uuid: "B", visibleFrame: area.offsetBy(dx: 0, dy: 900)), window.offsetBy(dx: -720, dy: 900)),
    ])
    func foundScreenKeepsWindowPartlyOutside(_ screen: LiveScreen, _ expected: CGRect) throws {
        let window = CGRect(x: -360, y: 200, width: 720, height: 350)
        #expect(try frame(of: saved(frame: window), on: [screen]) == expected)
    }

    /// The far screen comes first, on the right, then below.
    @Test(arguments: [CGPoint(x: 1440, y: 10), CGPoint(x: 0, y: 900)])
    func duplicateUUIDClosest(_ far: CGPoint) throws {
        let screens = [
            LiveScreen(uuid: "A", visibleFrame: Self.area.offsetBy(dx: far.x, dy: far.y)),
            LiveScreen(uuid: "A", visibleFrame: Self.area.offsetBy(dx: 0, dy: 10)),
        ]
        #expect(try frame(of: saved(), on: screens) == Self.window.offsetBy(dx: 0, dy: 10))
    }

    @Test func sameSizeScreen() throws {
        let screens = [
            LiveScreen(uuid: "B", visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1055)),
            LiveScreen(uuid: "C", visibleFrame: Self.area.offsetBy(dx: 1920, dy: 0)),
        ]
        #expect(try frame(of: saved(), on: screens) == Self.window.offsetBy(dx: 1920, dy: 0))
    }

    @Test func sameSizeClosest() throws {
        let screens = [
            LiveScreen(uuid: "B", visibleFrame: Self.area.offsetBy(dx: -1440, dy: 0)),
            LiveScreen(uuid: "C", visibleFrame: Self.area.offsetBy(dx: 0, dy: 900)),
        ]
        #expect(try frame(of: saved(), on: screens) == Self.window.offsetBy(dx: 0, dy: 900))
    }

    /// The first screen has no identifier either, but not the size of the saved one.
    @Test func missingUUIDsDoNotMatch() throws {
        let screens = [
            LiveScreen(uuid: nil, visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1055)),
            LiveScreen(uuid: "C", visibleFrame: Self.area.offsetBy(dx: 1920, dy: 0)),
        ]
        #expect(try frame(of: saved(uuid: nil), on: screens) == Self.window.offsetBy(dx: 1920, dy: 0))
    }

    @Test(arguments: [
        (window, scaled),
        // Half outside on the left: brought back to the edge.
        (CGRect(x: -360, y: 200, width: 720, height: 350), scaled.offsetBy(dx: -640, dy: 0)),
    ])
    func missingScreenGoesMain(_ window: CGRect, _ expected: CGRect) throws {
        let screens = [
            LiveScreen(uuid: "B", visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415)),
            LiveScreen(uuid: "C", visibleFrame: CGRect(x: 2560, y: 0, width: 1920, height: 1055)),
        ]
        #expect(try frame(of: saved(frame: window), on: screens) == expected)
    }

    /// Larger than the only screen left, it shrinks with it.
    @Test func missingLargeScreenShrinksWindow() throws {
        let large = saved(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1415), area: CGRect(x: 0, y: 0, width: 2560, height: 1415))
        #expect(try frame(of: large, on: [LiveScreen(uuid: "B", visibleFrame: Self.area)]) == Self.area)
    }

    @Test func emptySavedScreen() throws {
        let window = saved(frame: CGRect(x: 1200, y: 200, width: 720, height: 350), area: .zero)
        #expect(
            try frame(of: window, on: [LiveScreen(uuid: "A", visibleFrame: Self.area)])
                == CGRect(x: 720, y: 200, width: 720, height: 350))
    }

    @Test func noScreens() throws {
        #expect(try frame(of: saved(), on: []) == Self.window)
    }

    @Test func sameScreenKeepsFrame() throws {
        let window = CGRect(x: 100.5, y: 200.5, width: 720, height: 350)
        #expect(
            try frame(of: saved(frame: window), on: [LiveScreen(uuid: "A", visibleFrame: Self.area)]) == window)
    }

    // MARK: Steps

    /// The list is not in order, and its ranks have gaps: a step names a window by its place in the list.
    @Test func backToFront() {
        let steps = steps(
            [saved("B", order: 2), saved("A", order: 0), saved("C", order: 5)],
            live: [live(10, "A"), live(11, "B"), live(12, "C")])
        #expect(
            steps == [
                .place(saved: 2, live: 12, frame: Self.window), .place(saved: 0, live: 11, frame: Self.window),
                .place(saved: 1, live: 10, frame: Self.window),
            ])
    }

    @Test func opensClosedApp() {
        let steps = steps(
            [saved(app: Self.safari, order: 0), saved(order: 1)], running: [Self.notes], live: [live(10)])
        #expect(
            steps == [
                .openApp(bundleID: Self.safari, saved: [0]), .place(saved: 1, live: 10, frame: Self.window),
            ])
    }

    @Test func opensAppOnce() {
        let steps = steps([saved("A", order: 0), saved("B", order: 1)], running: [])
        #expect(steps == [.openApp(bundleID: Self.notes, saved: [1, 0])])
    }

    @Test func closedNotOpened() {
        #expect(steps([saved()], opensClosedApps: false, running: []) == [.skip(saved: 0, reason: .appClosed)])
    }

    @Test(arguments: [true, false])
    func notInstalled(_ opensClosedApps: Bool) {
        let steps = steps([saved()], opensClosedApps: opensClosedApps, running: [], installed: [])
        #expect(steps == [.skip(saved: 0, reason: .appNotFound)])
    }

    /// Being open is enough: `installed` only matters for a closed app.
    @Test func runningAppNeedsNoInstall() {
        let steps = steps([saved()], installed: [], live: [live(10)])
        #expect(steps == [.place(saved: 0, live: 10, frame: Self.window)])
    }

    @Test func emptyLayout() {
        #expect(steps([], live: [live(10)]).isEmpty)
    }

    // MARK: Report

    @Test func allPlacedOnlyWhenNothingMissed() {
        #expect(ApplyReport(placed: 2, missed: []).allPlaced)
        #expect(!ApplyReport(placed: 2, missed: [.init(name: "Safari", reason: .fullScreen)]).allPlaced)
    }
}
