// SPDX-License-Identifier: GPL-3.0-or-later

/// The Mac a Brewfile is read for: a line can end with `if Hardware::CPU.arm?`.
public struct BrewfileHost: Sendable {
    public enum Architecture: Sendable { case arm, intel }

    public let architecture: Architecture

    public static var current: Self {
        #if arch(arm64)
            Self(architecture: .arm)
        #else
            Self(architecture: .intel)
        #endif
    }
}

/// A `tap`, `brew` or `cask` line Nifto can import.
public struct BrewfileEntry: Sendable, Equatable {
    public enum Kind: Sendable { case tap, formula, cask }

    public let kind: Kind
    /// As written in the file: neither lowercased nor shortened.
    public let name: String
    /// The first one of the entry. Starts at 1.
    public let line: Int
    /// The address of `tap "user/repo", "https://…"`.
    public let remote: String?
    /// Only `pin: true`; any other value is in `optionsLeftOut`.
    public let pin: Bool
    /// The names of the other options, in file order.
    public let optionsLeftOut: [String]
}

/// A statement Nifto does not import, and why. A block is one statement, however many lines it has.
public struct BrewfileSkippedLine: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// A line for another tool than brew, with its keyword (`mas`).
        case needsAnotherTool(String)
        /// Anything Nifto would have to run to understand: a method call, a block, an unknown condition…
        case rubyCode
        /// Its condition is false on this Mac.
        case notForThisMac
        case invalidName
        /// `cask_args`: options for the casks of the file, no package.
        case optionsOnly
    }

    /// The first one of the statement. Starts at 1.
    public let line: Int
    /// The text of that line, trimmed, 120 characters at most.
    public let text: String
    public let reason: Reason
}

/// What a Brewfile holds, read without running it.
public struct BrewfileDocument: Sendable, Equatable {
    public let entries: [BrewfileEntry]
    public let skipped: [BrewfileSkippedLine]
}

/// Why a whole Brewfile is refused.
public enum BrewfileRefusal: Error, Sendable, Equatable {
    /// Larger than 1 MB (1 048 576 bytes).
    case tooLarge
    /// More than 2 000 entries and other statements.
    case tooManyEntries
    /// Or a comment at the top names another encoding.
    case notUTF8
    /// Ruby can't read the file, nor can brew. The line starts at 1.
    case invalidRuby(line: Int)
    /// `return`, `exit`, `raise`…: Ruby may stop before the next lines.
    case earlyExit(line: Int)
}

/// Homebrew's Ruby can't be found, or did not give an answer Nifto understands.
public enum BrewfileReadError: Error {
    case noHomebrewRuby
}
