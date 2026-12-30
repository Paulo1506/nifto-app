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

final class WindowPlacer {
    private struct Target {
        let frame: CGRect
        var zone: WindowZone?

        func origin(for size: CGSize) -> CGPoint {
            guard let zone else { return frame.origin }
            return ZoneFrame.origin(of: size, in: frame, zone: zone)
        }
    }

    private struct SizeRefusal: Equatable {
        let asked: CGRect
        let left: CGRect
    }

    private let access: any WindowAccessing
    private let screens: () -> [ScreenFrames]
    private let pause: () -> Void
    private var memory = RestoreMemory()
    private var mayHaveMoved = false
    private var sizeRefusals: [CGWindowID: SizeRefusal] = [:]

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
            let area = ZoneFrame.compute(zone, in: screen.visible, margin: margin, windowSize: frame.size)
            return Target(frame: area, zone: zone)
        }
    }

    func moveFront(toNextScreen: Bool) -> PlaceOutcome {
        placeFront { frame, screens in
            let frames = screens.map(\.frame)
            let current = ScreenPick.holdingMost(of: frame, screens: frames) ?? 0
            let other =
                toNextScreen
                ? ScreenOrder.next(after: current, in: frames) : ScreenOrder.previous(before: current, in: frames)
            return other.map {
                let moved = ScreenMove.relative(frame, from: screens[current].visible, to: screens[$0].visible)
                return Target(frame: Self.whole(moved, on: screens[$0], among: screens))
            }
        }
    }

    func place(_ window: WindowHandle, at frame: CGRect) -> PlaceOutcome {
        do {
            if let outcome = try refusal(of: window) { return outcome }
            return try moveAndRemember(window, to: Target(frame: frame))
        } catch {
            return PlaceOutcome(error)
        }
    }

    func restoreFront() -> PlaceOutcome {
        do {
            guard let window = try access.frontWindow() else { return .noWindow }
            if let outcome = try refusal(of: window) { return outcome }
            let number = access.number(of: window)
            guard let kept = memory.kept(for: number) else { return .notPlaceable }
            let target = Target(frame: Self.frame(of: kept, on: screens()))
            let outcome = try move(window, to: target) { start, end in
                memory.restoreFailed(number, from: start, to: end)
            }
            if outcome == .placed { memory.forget(number) }
            return outcome
        } catch {
            return PlaceOutcome(error)
        }
    }

    private static func frame(of kept: RestoreMemory.Kept, on screens: [ScreenFrames]) -> CGRect {
        guard let screen = screens.first(where: { $0.frame == kept.screen }) else {
            return screens.first.map { FrameFit.shrinkInside(kept.frame, visible: $0.visible) } ?? kept.frame
        }
        return whole(kept.frame, on: screen, among: screens)
    }

    // With separate Spaces, macOS 27.0.1 moves or cuts a window put across two screens, shortly after the write.
    private static func whole(_ frame: CGRect, on screen: ScreenFrames, among screens: [ScreenFrames]) -> CGRect {
        guard !ScreenPick.isOnlyOn(screen.frame, frame, screens: screens.map(\.frame)) else { return frame }
        return FrameFit.shrinkInside(frame, visible: screen.visible)
    }

    private func moveAndRemember(
        _ window: WindowHandle, to target: Target
    ) throws(WindowAccessError) -> PlaceOutcome {
        let number = access.number(of: window)
        let allScreens = screens()
        return try move(window, to: target) { start, end in
            let screen = ScreenPick.holdingTitleBar(of: start, screens: allScreens.map(\.frame)).map { allScreens[$0] }
            let frame = screen.map { Self.whole(start, on: $0, among: allScreens) } ?? start
            let kept = RestoreMemory.Kept(frame: frame, screen: screen?.frame)
            memory.placed(number, from: start, keeping: kept, to: end)
        }
    }

    /// `end` is `nil` when the window may have moved to a place that cannot be read.
    private func move(
        _ window: WindowHandle, to target: Target, remember: (_ start: CGRect, _ end: CGRect?) -> Void
    ) throws(WindowAccessError) -> PlaceOutcome {
        let start = try access.frame(of: window)
        let number = access.number(of: window)
        let isRefused = sizeRefusals[number] == SizeRefusal(asked: target.frame, left: start)
        mayHaveMoved = false
        do {
            let outcome = try move(window, to: target, insisting: !isRefused)
            let end = try? access.frame(of: window)
            sizeRefusals[number] = end.flatMap {
                $0.size == target.frame.size ? nil : SizeRefusal(asked: target.frame, left: $0)
            }
            if end != nil || mayHaveMoved { remember(start, end) }
            return outcome
        } catch {
            if mayHaveMoved { remember(start, nil) }
            throw error
        }
    }

    private func placeFront(at target: (CGRect, [ScreenFrames]) -> Target?) -> PlaceOutcome {
        do {
            guard let window = try access.frontWindow() else { return .noWindow }
            if let outcome = try refusal(of: window) { return outcome }
            guard let target = target(try access.frame(of: window), screens()) else { return .notPlaceable }
            return try moveAndRemember(window, to: target)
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

    private func move(
        _ window: WindowHandle, to target: Target, insisting: Bool
    ) throws(WindowAccessError) -> PlaceOutcome {
        let frame = target.frame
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
        let firstSize = try access.frame(of: window).size
        let mayGrowOnceMoved =
            canResize && insisting
            && Self.isStoppedByAnEdge(
                from: start, to: firstSize, asked: frame.size, on: Self.screen(of: start, in: allScreens))
        let origin = mayGrowOnceMoved ? frame.origin : target.origin(for: firstSize)
        let isMoveAccepted = try setPosition(origin, of: window)
        if canResize {
            try setSize(frame.size, of: window)
            let changesScreen = Self.screen(of: start, in: allScreens)?.frame != screen?.frame
            let sizeNow = try access.frame(of: window).size
            if changesScreen || target.origin(for: sizeNow) != frame.origin {
                try growToSize(frame.size, window)
            }
            if insisting, let screen, allScreens.contains(where: { $0.frame.minY == screen.frame.maxY }) {
                try cutAtBottomEdge(to: frame, of: window, on: screen)
            }
        }

        let actual = try access.frame(of: window)
        guard isMoveAccepted || actual.origin == origin else { return .notPlaceable }
        // An app that moves its window late still shows the old place: only the size read back is used.
        var settled = CGRect(origin: target.origin(for: actual.size), size: actual.size)
        if let screen {
            let isTooLarge = actual.width > frame.width || actual.height > frame.height
            if isTooLarge || !screen.frame.intersects(settled) {
                settled = FrameFit.keepInside(settled, visible: screen.visible)
            }
        }
        if settled.origin != origin || actual.size != frame.size {
            _ = try setPosition(settled.origin, of: window)
        }
        return .placed
    }

    // A window grows only to the edge of its screen, so not at all when it touches it (macOS 27.0.1): it takes the rest
    // once moved. An app that refuses the size looks the same.
    private static func isStoppedByAnEdge(
        from start: CGRect, to size: CGSize, asked: CGSize, on screen: ScreenFrames?
    ) -> Bool {
        guard let edge = screen?.visible else { return false }
        return (size.width < asked.width && (size.width > start.width || start.maxX >= edge.maxX))
            || (size.height < asked.height && (size.height > start.height || start.maxY >= edge.maxY))
    }

    // After a move to a larger screen, the size can stay cut to the old one for a few milliseconds.
    private func growToSize(_ size: CGSize, _ window: WindowHandle) throws(WindowAccessError) {
        for _ in 0..<5 {
            let actual = try access.frame(of: window).size
            guard actual.width < size.width || actual.height < size.height else { return }
            pause()
            try setSize(size, of: window)
        }
    }

    // The bottom edge of a window sticks to a screen just below (macOS 27.0.1): a cut that leaves less than 24 points
    // between them is ignored without an error.
    private func cutAtBottomEdge(
        to frame: CGRect, of window: WindowHandle, on screen: ScreenFrames
    ) throws(WindowAccessError) {
        let size = frame.size
        guard frame.maxY > screen.visible.maxY - 24, try access.frame(of: window).height > size.height else { return }
        try setSize(CGSize(width: size.width, height: size.height - 40), of: window)
        _ = try isTaken { () throws(WindowAccessError) in try access.setSize(size, of: window) }
    }

    private func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError) {
        guard try access.frame(of: window).size != size else { return }
        _ = try isTaken { () throws(WindowAccessError) in try access.setSize(size, of: window) }
    }

    private func setPosition(_ position: CGPoint, of window: WindowHandle) throws(WindowAccessError) -> Bool {
        guard try access.frame(of: window).origin != position else { return true }
        return try isTaken { () throws(WindowAccessError) in try access.setPosition(position, of: window) }
    }

    private func isTaken(_ write: () throws(WindowAccessError) -> Void) throws(WindowAccessError) -> Bool {
        do {
            let isAccepted = try isAccepted(write)
            if isAccepted { mayHaveMoved = true }
            return isAccepted
        } catch {
            // A slow app applies the write after the call has given up.
            if error == .appNotAnswering { mayHaveMoved = true }
            throw error
        }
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
