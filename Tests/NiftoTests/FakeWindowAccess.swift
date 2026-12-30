// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices

@testable import Nifto

/// Every write is logged, those that fail too.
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
    var number: CGWindowID = 1
    var minimumSize = CGSize.zero
    var maximumSize = CGSize(width: CGFloat.infinity, height: .infinity)
    /// The top of the screen just below. The bottom edge of the window sticks to it, as with AppKit: a cut that leaves
    /// less than 24 points is accepted without effect, and a window that grows stops there.
    var screenBelow = CGFloat.infinity
    /// A window that grows stops there too.
    var rightEdge = CGFloat.infinity
    /// How many size writes are accepted without effect.
    var ignoredSizeWrites = 0
    /// A new size is seen only after this many more reads.
    var readsBeforeNewSize = 0
    var movesDespiteItsError = false
    var resizesDespiteItsError = false
    var shiftOnResize: CGFloat = 0
    /// The moves are accepted, and not seen by the reads.
    var movesLate = false
    var moveOffset: CGFloat = 0
    /// The largest size taken until `pausesBeforeFullSize` pauses are over.
    var cutSize: CGSize?
    var pausesBeforeFullSize = 0
    var isEnhancedUIOn = false
    var enhancedUIWriteError: WindowAccessError?
    var errors: [Operation: WindowAccessError] = [:]
    var successesBeforeError = 0
    private(set) var writes: [Write] = []
    private(set) var callsAfterError = 0
    private(set) var pauses = 0

    var positionWrites: Int { writes.count { if case .position = $0 { true } else { false } } }

    private var reads = 0
    private var lateSizes: [(read: Int, size: CGSize)] = []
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

    func number(of window: WindowHandle) -> CGWindowID { number }

    func frame(of window: WindowHandle) throws(WindowAccessError) -> CGRect {
        try answer(.frame)
        reads += 1
        while let late = lateSizes.first, late.read <= reads {
            frame.size = late.size
            lateSizes.removeFirst()
        }
        return frame
    }

    func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError) {
        writes.append(.size(size.width, size.height))
        if resizesDespiteItsError { frame.size = size }
        try answer(.setSize)
        guard ignoredSizeWrites == 0 else {
            ignoredSizeWrites -= 1
            return
        }
        guard readsBeforeNewSize == 0 else {
            lateSizes.append((reads + readsBeforeNewSize, size))
            return
        }
        let largest = if let cutSize, pauses < pausesBeforeFullSize { cutSize } else { size }
        let height = heightNearTheScreenBelow(min(size.height, largest.height, maximumSize.height))
        let width = min(size.width, largest.width, maximumSize.width)
        frame.size = CGSize(
            width: max(
                width > frame.width ? stopped(width, from: frame.width, at: rightEdge - frame.minX) : width,
                minimumSize.width),
            height: max(height, minimumSize.height))
        frame.origin.x += shiftOnResize
    }

    private func heightNearTheScreenBelow(_ height: CGFloat) -> CGFloat {
        if height < frame.height { return frame.minY + height > screenBelow - 24 ? frame.height : height }
        return stopped(height, from: frame.height, at: screenBelow - frame.minY)
    }

    private func stopped(_ length: CGFloat, from current: CGFloat, at limit: CGFloat) -> CGFloat {
        max(min(length, limit), current)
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
