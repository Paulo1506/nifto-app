// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore

struct ScreenFrames {
    let frame: CGRect
    let visible: CGRect
}

enum ScreenList {
    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func current() -> [ScreenFrames] {
        let height = mainHeight
        return NSScreen.screens.map {
            ScreenFrames(
                frame: CoordinateFlip.flip($0.frame, mainScreenHeight: height),
                visible: CoordinateFlip.flip($0.visibleFrame, mainScreenHeight: height))
        }
    }
}

enum PlaceOutcome {
    case placed, noWindow, notPlaceable, noPermission, appNotAnswering
}

struct WindowPlacer {
    private let access: any WindowAccessing
    private let screens: () -> [ScreenFrames]
    private let pause: () -> Void

    init(
        access: any WindowAccessing = LiveWindowAccess(),
        screens: @escaping () -> [ScreenFrames] = { ScreenList.current() },
        pause: @escaping () -> Void = { Thread.sleep(forTimeInterval: 0.02) }
    ) {
        self.access = access
        self.screens = screens
        self.pause = pause
    }

    func placeFront(in zone: WindowZone, margin: CGFloat) -> PlaceOutcome {
        placeFront { frame, screens in
            guard let screen = Self.screen(of: frame, in: screens) else { return nil }
            return ZoneFrame.compute(zone, in: screen.visible, margin: margin, windowSize: frame.size)
        }
    }

    func moveFront(toNextScreen: Bool) -> PlaceOutcome {
        placeFront { frame, screens in
            let frames = screens.map(\.frame)
            let current = ScreenPick.holdingMost(of: frame, screens: frames) ?? 0
            let other =
                toNextScreen
                ? ScreenOrder.next(after: current, in: frames) : ScreenOrder.previous(before: current, in: frames)
            return other.map { ScreenMove.relative(frame, from: screens[current].visible, to: screens[$0].visible) }
        }
    }

    func place(_ window: WindowHandle, at frame: CGRect) -> PlaceOutcome {
        do {
            if let outcome = try refusal(of: window) { return outcome }
            return try move(window, to: frame)
        } catch {
            return PlaceOutcome(error)
        }
    }

    private func placeFront(at target: (CGRect, [ScreenFrames]) -> CGRect?) -> PlaceOutcome {
        do {
            guard let window = try access.frontWindow() else { return .noWindow }
            if let outcome = try refusal(of: window) { return outcome }
            guard let frame = target(try access.frame(of: window), screens()) else { return .notPlaceable }
            return try move(window, to: frame)
        } catch {
            return PlaceOutcome(error)
        }
    }

    private func refusal(of window: WindowHandle) throws(WindowAccessError) -> PlaceOutcome? {
        guard try access.kind(of: window) == .standard else { return .notPlaceable }
        return try access.isOnShownSpace(window) ? nil : .noWindow
    }

    private static func screen(of frame: CGRect, in screens: [ScreenFrames]) -> ScreenFrames? {
        ScreenPick.holdingMost(of: frame, screens: screens.map(\.frame)).map { screens[$0] } ?? screens.first
    }

    private func move(_ window: WindowHandle, to frame: CGRect) throws(WindowAccessError) -> PlaceOutcome {
        let start = try access.frame(of: window)
        let allScreens = screens()
        let screen = Self.screen(of: frame, in: allScreens)
        let canResize = try access.canResize(window)
        let wasEnhanced = try access.isEnhancedUIOn(for: window)
        defer { if wasEnhanced { try? access.setEnhancedUI(true, for: window) } }
        if wasEnhanced {
            _ = try isAccepted { () throws(WindowAccessError) in try access.setEnhancedUI(false, for: window) }
        }

        if canResize { try setSize(frame.size, of: window) }
        let isMoveAccepted = try setPosition(frame.origin, of: window)
        if canResize {
            try setSize(frame.size, of: window)
            if Self.screen(of: start, in: allScreens)?.frame != screen?.frame {
                try growToSize(frame.size, window)
            }
        }

        let actual = try access.frame(of: window)
        guard isMoveAccepted || actual.origin == frame.origin else { return .notPlaceable }
        if actual.width > frame.width || actual.height > frame.height, let screen {
            // An app that moves its window late still shows the old place: only the size read back is used.
            let asked = CGRect(origin: frame.origin, size: actual.size)
            _ = try setPosition(FrameFit.keepInside(asked, visible: screen.visible).origin, of: window)
        }
        return .placed
    }

    // Just after a move to a larger screen, the size can stay cut to the old one for a few milliseconds.
    private func growToSize(_ size: CGSize, _ window: WindowHandle) throws(WindowAccessError) {
        for _ in 0..<5 {
            let actual = try access.frame(of: window).size
            guard actual.width < size.width || actual.height < size.height else { return }
            pause()
            try setSize(size, of: window)
        }
    }

    private func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError) {
        guard try access.frame(of: window).size != size else { return }
        _ = try isAccepted { () throws(WindowAccessError) in try access.setSize(size, of: window) }
    }

    private func setPosition(_ position: CGPoint, of window: WindowHandle) throws(WindowAccessError) -> Bool {
        guard try access.frame(of: window).origin != position else { return true }
        return try isAccepted { () throws(WindowAccessError) in try access.setPosition(position, of: window) }
    }

    private func isAccepted(_ write: () throws(WindowAccessError) -> Void) throws(WindowAccessError) -> Bool {
        do {
            try write()
            return true
        } catch {
            guard error == .failed else { throw error }
            return false
        }
    }
}

extension PlaceOutcome {
    fileprivate init(_ error: WindowAccessError) {
        self =
            switch error {
            case .noPermission: .noPermission
            case .appNotAnswering: .appNotAnswering
            case .failed: .notPlaceable
            }
    }
}
