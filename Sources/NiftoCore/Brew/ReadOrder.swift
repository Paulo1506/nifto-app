// SPDX-License-Identifier: GPL-3.0-or-later

/// Which of several reads running side by side may show its answer: a read is never stopped for another one.
public struct ReadOrder: Sendable {
    private var started = 0
    /// The last read whose answer no longer matters, nor those of the reads before it.
    private var settled = 0

    public init() {}

    public var hasStarted: Bool { started > 0 }

    public var isWaiting: Bool { started > settled }

    public mutating func start() -> Int {
        started += 1
        return started
    }

    /// False when a newer read already showed its answer, or when what this one read has changed since.
    public mutating func canShow(_ read: Int) -> Bool {
        guard read > settled else { return false }
        settled = read
        return true
    }

    /// What they read has changed.
    public mutating func dropStarted() { settled = started }
}
