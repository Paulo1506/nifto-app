// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization

/// Lines with stable ids, not one `String`: a lazy list then draws only what is visible.
public struct OutputLog: Sendable, Equatable {

    public struct Line: Sendable, Equatable, Identifiable {
        public let id: Int
        public let text: String
    }

    public private(set) var lines: [Line] = []
    public private(set) var partialLine = ""
    public let maxLines: Int
    private var nextID = 0
    /// The next chunk may start with the "\n" of this "\r".
    private var endsWithCarriageReturn = false

    public init(maxLines: Int = 5_000) {
        self.maxLines = maxLines
    }

    public var isEmpty: Bool { lines.isEmpty && partialLine.isEmpty }

    public var lastID: Int? { partialLine.isEmpty ? lines.last?.id : nextID }

    public var displayLines: [Line] {
        partialLine.isEmpty ? lines : lines + [Line(id: nextID, text: partialLine)]
    }

    public var text: String {
        (lines.map(\.text) + (partialLine.isEmpty ? [] : [partialLine])).joined(separator: "\n")
    }

    public mutating func append(_ chunk: String) {
        let pending = partialLine + (endsWithCarriageReturn ? "\r" : "") + chunk
        // "\r\n" is a single Character in Swift: splitting on "\n" would miss it.
        let text = pending.replacingOccurrences(of: "\r\n", with: "\n")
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

    public func add(_ chunk: String) {
        let shouldSchedule = state.withLock { state in
            state.buffer += chunk
            defer { state.isScheduled = true }
            return !state.isScheduled
        }
        guard shouldSchedule else { return }
        Task { @MainActor [self] in
            try? await Task.sleep(for: interval)
            flush()
        }
    }

    @MainActor
    public func flush() {
        let text = state.withLock { state in
            defer { state = State() }
            return state.buffer
        }
        if !text.isEmpty { deliver(text) }
    }
}
