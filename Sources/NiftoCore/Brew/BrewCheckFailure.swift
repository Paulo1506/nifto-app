// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct BrewCheckFailure: Sendable, Codable, Equatable {

    public enum Reason: String, Sendable, Codable {
        case offline
        case busyElsewhere
        case notWritable
        case shallowClone
        case timedOut
        case other
    }

    public let reason: Reason
    public let date: Date
    public let lastLines: [String]

    public init(reason: Reason, date: Date, lastLines: [String]) {
        self.reason = reason
        self.date = date
        self.lastLines = lastLines
    }

    public init(_ knownReason: Reason? = nil, output: String, date: Date) {
        self.init(
            reason: knownReason ?? Self.reason(in: output), date: date, lastLines: Self.lastLines(of: output))
    }

    public func isRepaired(by lastSuccess: Date?, now: Date) -> Bool {
        BrewFreshness.hasMoved(from: date, to: lastSuccess, now: now)
    }

    /// Two wordings for the same failure: brew's messages changed after 7.0.22 (`cmd/update.sh`, `utils/lock.sh`).
    public static func reason(in output: String) -> Reason {
        // "Permission denied (publickey)" is a server refusing an SSH key, for a private source.
        let isFileRefused = output.replacingOccurrences(of: "Permission denied (", with: "").contains(
            "Permission denied")
        // First: brew also says "Cannot lock" for a lock file it may not open (Homebrew 7.0.22).
        if isFileRefused { return .notWritable }
        let patterns: [(Reason, [String])] = [
            (.busyElsewhere, ["Another `brew update` process is already running", "Cannot lock "]),
            (
                .notWritable,
                [
                    " is not writable.", "Homebrew cannot write to ",
                    "Can't create `brew update` lock", "cannot create a lock for `brew update`",
                ]
            ),
            (.shallowClone, [" is a shallow clone."]),
            (.offline, ["Could not resolve host", "Failed to connect to "]),
        ]
        return patterns.first { $0.1.contains(where: output.contains) }?.0 ?? .other
    }

    public static func lastLines(of output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).suffix(20).map(String.init)
    }
}
