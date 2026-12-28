// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices

@testable import Nifto

/// One window in front. Every write is logged, those that fail too.
final class FakeWindowAccess: WindowAccessing {
    enum Write: Equatable {
        case size(CGFloat, CGFloat)
        case position(CGFloat, CGFloat)
        case enhancedUI(Bool)
    }

    enum Operation: CaseIterable {
        case frontWindow, kind, space, enhancedUI, canResize, frame, setSize, setPosition
    }

    static let window = WindowHandle.other(pid: 0, element: AXUIElementCreateSystemWide())

    var hasWindow = true
    var kind = WindowKind.standard
    var isOnShownSpace = true
    var canResize = true
    var frame: CGRect
    var minimumSize = CGSize.zero
    /// How many size writes are accepted without effect.
    var ignoredSizeWrites = 0
    var movesDespiteItsError = false
    /// How far the app shifts its window at each new size.
    var shiftOnResize: CGFloat = 0
    /// The moves are accepted, and not seen by the reads.
    var movesLate = false
    /// How far from the place asked for the app puts its window.
    var moveOffset: CGFloat = 0
    /// The largest size taken until `pausesBeforeFullSize` pauses are over.
    var cutSize: CGSize?
    var pausesBeforeFullSize = 0
    var isEnhancedUIOn = false
    var enhancedUIWriteError: WindowAccessError?
    var errors: [Operation: WindowAccessError] = [:]
    /// How many calls succeed before the one that throws.
    var successesBeforeError = 0
    private(set) var writes: [Write] = []
    /// The reads and writes made after the first error.
    private(set) var callsAfterError = 0
    private(set) var pauses = 0

    private var hasThrown = false
    private var successes: [Operation: Int] = [:]

    init(frame: CGRect = CGRect(x: 100, y: 100, width: 300, height: 200)) { self.frame = frame }

    private func answer(_ operation: Operation) throws(WindowAccessError) {
        if hasThrown { callsAfterError += 1 }
        guard let error = errors[operation] else { return }
        guard successes[operation, default: 0] >= successesBeforeError else {
            successes[operation, default: 0] += 1
            return
        }
        hasThrown = true
        throw error
    }

    func pause() { pauses += 1 }

    func frontWindow() throws(WindowAccessError) -> WindowHandle? {
        try answer(.frontWindow)
        return hasWindow ? Self.window : nil
    }

    func kind(of window: WindowHandle) throws(WindowAccessError) -> WindowKind {
        try answer(.kind)
        return kind
    }

    func isOnShownSpace(_ window: WindowHandle) throws(WindowAccessError) -> Bool {
        try answer(.space)
        return isOnShownSpace
    }

    func canResize(_ window: WindowHandle) throws(WindowAccessError) -> Bool {
        try answer(.canResize)
        return canResize
    }

    func frame(of window: WindowHandle) throws(WindowAccessError) -> CGRect {
        try answer(.frame)
        return frame
    }

    func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError) {
        writes.append(.size(size.width, size.height))
        try answer(.setSize)
        guard ignoredSizeWrites == 0 else {
            ignoredSizeWrites -= 1
            return
        }
        let largest = if let cutSize, pauses < pausesBeforeFullSize { cutSize } else { size }
        frame.size = CGSize(
            width: max(min(size.width, largest.width), minimumSize.width),
            height: max(min(size.height, largest.height), minimumSize.height))
        frame.origin.x += shiftOnResize
    }

    func setPosition(_ position: CGPoint, of window: WindowHandle) throws(WindowAccessError) {
        writes.append(.position(position.x, position.y))
        if movesDespiteItsError { frame.origin = position }
        try answer(.setPosition)
        if movesLate { return }
        frame.origin = CGPoint(x: position.x + moveOffset, y: position.y)
    }

    func isEnhancedUIOn(for window: WindowHandle) throws(WindowAccessError) -> Bool {
        try answer(.enhancedUI)
        return isEnhancedUIOn
    }

    func setEnhancedUI(_ isOn: Bool, for window: WindowHandle) throws(WindowAccessError) {
        writes.append(.enhancedUI(isOn))
        if let enhancedUIWriteError { throw enhancedUIWriteError }
        isEnhancedUIOn = isOn
    }
}
