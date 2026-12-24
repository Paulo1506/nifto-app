// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Why a `brew update` failed, and what brew printed last.
public struct BrewCheckFailure: Sendable, Codable, Equatable {

    public enum Reason: String, Sendable, Codable {
        case offline
        /// Another brew, in Terminal for example, is updating Homebrew or downloading its catalogue.
        case busyElsewhere
        /// The user may not write in Homebrew's folder.
        case notWritable
        /// homebrew/core or homebrew/cask was cloned without its history: brew refuses to update it.
        case shallowClone
        case timedOut
        case other
    }

    public let reason: Reason
    public let date: Date
    /// The end of brew's output (`lastLines(of:)`).
    public let lastLines: [String]

    public init(reason: Reason, date: Date, lastLines: [String]) {
        self.reason = reason
        self.date = date
        self.lastLines = lastLines
    }

    /// The reason brew's output gives. Two wordings for the same line: brew's messages changed after 7.0.22
    /// (`cmd/update.sh`, `utils/lock.sh`).
    public static func reason(in output: String) -> Reason {
        // "Permission denied (publickey)" is a server refusing an SSH key, for a private source.
        let isFileRefused = output.replacingOccurrences(of: "Permission denied (", with: "").contains(
            "Permission denied")
        // First: brew also says "Cannot lock" for a lock file it may not open.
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
            // git's words, for a host without an address and for one that does not answer.
            (.offline, ["Could not resolve host", "Failed to connect to "]),
        ]
        return patterns.first { $0.1.contains(where: output.contains) }?.0 ?? .other
    }

    /// The last 20 lines that are not empty.
    public static func lastLines(of output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).suffix(20).map(String.init)
    }
}
