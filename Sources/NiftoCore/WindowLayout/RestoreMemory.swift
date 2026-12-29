// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

public struct RestoreMemory {
    public struct Kept: Equatable {
        public let frame: CGRect
        /// The whole frame of the screen to bring the window back to.
        public let screen: CGRect?

        public init(frame: CGRect, screen: CGRect?) {
            self.frame = frame
            self.screen = screen
        }
    }

    private struct Entry {
        var kept: Kept
        /// `nil` when a move stopped halfway: where it left the window is not known.
        var placedFrame: CGRect?
    }

    private var entries: [CGWindowID: Entry] = [:]

    public init() {}

    public func kept(for window: CGWindowID) -> Kept? {
        entries[window]?.kept
    }

    public mutating func placed(_ window: CGWindowID, from start: CGRect, keeping new: Kept, to end: CGRect?) {
        guard start != end else { return }
        var entry = entries[window] ?? Entry(kept: new, placedFrame: start)
        if let placedFrame = entry.placedFrame, placedFrame != start { entry.kept = new }
        entry.placedFrame = end
        entries[window] = entry
    }

    public mutating func restoreFailed(_ window: CGWindowID, from start: CGRect, to end: CGRect?) {
        guard start != end else { return }
        entries[window]?.placedFrame = end
    }

    public mutating func forget(_ window: CGWindowID) {
        entries[window] = nil
    }
}
