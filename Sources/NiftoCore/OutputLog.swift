// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization

/// Command output stored as numbered lines, with a size limit.
///
/// Showing a single huge `String` makes SwiftUI lay out all of it at every update.
/// Lines with stable ids let a lazy list draw only what is visible.
public struct OutputLog: Sendable, Equatable {

    public struct Line: Sendable, Equatable, Identifiable {
        public let id: Int
        public let text: String
    }

    public private(set) var lines: [Line] = []
    /// Text after the last newline, not finished yet.
    public private(set) var partialLine = ""
    public let maxLines: Int
    private var nextID = 0
    /// The last chunk ended right after a "\r": the next text redraws the line,
    /// or ends it if it starts with "\n".
    private var endsWithCarriageReturn = false

    public init(maxLines: Int = 5_000) {
        self.maxLines = maxLines
    }

    public var isEmpty: Bool { lines.isEmpty && partialLine.isEmpty }

    /// Id of the last visible line, to scroll to it.
    public var lastID: Int? { partialLine.isEmpty ? lines.last?.id : nextID }

    /// All lines including the unfinished one, ready to display.
    public var displayLines: [Line] {
        partialLine.isEmpty ? lines : lines + [Line(id: nextID, text: partialLine)]
    }

    /// The whole text, for copying.
    public var text: String {
        (lines.map(\.text) + (partialLine.isEmpty ? [] : [partialLine])).joined(separator: "\n")
    }

    public mutating func append(_ chunk: String) {
        let pending = partialLine + (endsWithCarriageReturn ? "\r" : "") + chunk
        // "\r\n" is a single Character in Swift, so splitting on "\n" would miss it: make it "\n".
        let text = pending.replacingOccurrences(of: "\r\n", with: "\n")
        // brew redraws progress bars with "\r": keep only the last state of such a line.
        let pieces = text.split(separator: "\n", omittingEmptySubsequences: false)
        for piece in pieces.dropLast() {
            lines.append(Line(id: nextID, text: Self.lastCarriageSegment(piece)))
            nextID += 1
        }
        let last = pieces.last ?? ""
        partialLine = Self.lastCarriageSegment(last)
        endsWithCarriageReturn = last.hasSuffix("\r")
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
    }

    /// Appends what another log holds, as if its chunks had been added here.
    public mutating func append(_ log: Self) {
        append(log.lines.map { $0.text + "\n" }.joined() + log.partialLine + (log.endsWithCarriageReturn ? "\r" : ""))
    }

    public mutating func clear() {
        lines.removeAll()
        partialLine = ""
        endsWithCarriageReturn = false
    }

    private static func lastCarriageSegment(_ line: Substring) -> String {
        String(line.split(separator: "\r", omittingEmptySubsequences: true).last ?? "")
    }
}

/// Gathers chunks coming from a background thread and hands them to the main
/// thread at most every `interval`, so the UI updates a few times per second
/// instead of once per chunk.
///
/// Thread-safe: its mutable state lives in a `Mutex`, checked by the compiler.
public final class OutputCoalescer: Sendable {
    private struct State {
        var buffer = ""
        var isScheduled = false
    }

    private let state = Mutex(State())
    private let interval: Duration
    private let deliver: @MainActor (String) -> Void

    public init(interval: Duration = .milliseconds(100), deliver: @escaping @MainActor (String) -> Void) {
        self.interval = interval
        self.deliver = deliver
    }

    /// Callable from any thread.
    public func add(_ chunk: String) {
        let shouldSchedule = state.withLock { state in
            state.buffer += chunk
            defer { state.isScheduled = true }
            return !state.isScheduled
        }
        guard shouldSchedule else { return }
        // The compiler knows this task runs on the main actor: no runtime check needed.
        Task { @MainActor [self] in
            try? await Task.sleep(for: interval)
            flush()
        }
    }

    /// Delivers what is buffered now. Main thread only.
    @MainActor
    public func flush() {
        let text = state.withLock { state in
            defer { state = State() }
            return state.buffer
        }
        if !text.isEmpty { deliver(text) }
    }
}
