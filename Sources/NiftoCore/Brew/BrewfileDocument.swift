// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct BrewfileHost: Sendable {
    public enum Architecture: Sendable { case arm, intel }

    public let architecture: Architecture
    public let macOSMajorVersion: Int

    public static var current: Self {
        #if arch(arm64)
            let architecture = Architecture.arm
        #else
            let architecture = Architecture.intel
        #endif
        return Self(
            architecture: architecture, macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
}

public struct BrewfileEntry: Sendable, Equatable {
    public enum Kind: Sendable { case tap, formula, cask }

    public let kind: Kind
    public let name: String
    public let line: Int
    public let remote: String?
    public let pin: Bool
    public let optionsLeftOut: [String]
}

public struct BrewfileSkippedLine: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        case needsAnotherTool(String)
        case rubyCode
        case notForThisMac
        case invalidName
        case optionsOnly
    }

    public let line: Int
    public let text: String
    public let reason: Reason
}

public struct BrewfileDocument: Sendable, Equatable {
    public let entries: [BrewfileEntry]
    public let skipped: [BrewfileSkippedLine]
}

public enum BrewfileRefusal: Error, Sendable, Equatable {
    case tooLarge
    case tooManyEntries
    case notUTF8
    case invalidRuby(line: Int)
    case earlyExit(line: Int)
}

/// Also when it gave no answer Nifto understands.
public enum BrewfileReadError: Error {
    case noHomebrewRuby
}
