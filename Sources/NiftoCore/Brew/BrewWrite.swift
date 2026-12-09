// SPDX-License-Identifier: GPL-3.0-or-later

/// What a brew command can change, so the caller reloads exactly that once it is done.
public struct BrewArea: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// The installed packages.
    public static let packages = Self(rawValue: 1 << 0)
    /// Which packages have an update.
    public static let outdated = Self(rawValue: 1 << 1)
    /// Homebrew itself: its version and when its catalogue was last updated.
    public static let homebrew = Self(rawValue: 1 << 2)
    /// What a cleanup would free: old versions, cache, unused dependencies.
    public static let maintenance = Self(rawValue: 1 << 3)
}

/// A brew command whose output the user follows live, with what it changes.
///
/// Values only: building one checks every package name (`BrewValidation`), so a refused name
/// never reaches brew. Running it is the session's job.
public struct BrewWrite: Sendable, Equatable {
    public let arguments: [String]
    public let changes: BrewArea
    /// Exit codes that mean a normal outcome: `brew doctor` exits with 1 when it has warnings.
    public let acceptedExitCodes: Set<Int32>

    /// The command as the user would type it, shown above its output.
    public var commandLine: String { (["brew"] + arguments).joined(separator: " ") }

    private init(_ arguments: [String], changes: BrewArea, acceptedExitCodes: Set<Int32> = [0]) {
        self.arguments = arguments
        self.changes = changes
        self.acceptedExitCodes = acceptedExitCodes
    }

    /// Upgrades the named packages, or every outdated one when `names` is empty.
    /// The old versions it leaves behind are then for cleanup to free.
    public static func upgrade(_ names: [String], kind: BrewPackageKind?) throws -> Self {
        let arguments = names.isEmpty ? ["upgrade"] : try packageArguments("upgrade", names, kind)
        return Self(arguments, changes: [.packages, .outdated, .maintenance])
    }

    /// The new package may need a dependency cleanup listed as unused: it no longer is.
    public static func install(_ name: String, kind: BrewPackageKind) throws -> Self {
        Self(try packageArguments("install", [name], kind), changes: [.packages, .outdated, .maintenance])
    }

    /// `ignoringDependencies`: remove a formula even though other installed ones need it.
    /// Only after the user confirmed it, knowing which ones. Removing a package can leave
    /// dependencies nothing uses any more: cleanup then lists them.
    public static func uninstall(
        _ names: [String], kind: BrewPackageKind, ignoringDependencies: Bool = false
    ) throws -> Self {
        guard !names.isEmpty else { throw BrewError.invalidInput("") }
        let arguments = try packageArguments("uninstall", names, kind)
        return Self(
            ignoringDependencies ? arguments + ["--ignore-dependencies"] : arguments,
            changes: [.packages, .outdated, .maintenance])
    }

    /// Removes old versions and the cache; `pruneAllCache`: every downloaded file too.
    public static func cleanup(pruneAllCache: Bool) -> Self {
        Self(pruneAllCache ? ["cleanup", "--prune=all"] : ["cleanup"], changes: .maintenance)
    }

    /// Uninstalls the dependencies no installed package needs any more.
    public static let autoremove = Self(["autoremove"], changes: [.packages, .outdated, .maintenance])

    /// Updates Homebrew and its catalogue: the list of updates is measured against it.
    public static let update = Self(["update"], changes: [.homebrew, .outdated])

    /// Checks the installation. Changes nothing, but its report is read in the output panel,
    /// so it runs there like the other commands, one at a time.
    public static let doctor = Self(["doctor"], changes: [], acceptedExitCodes: [0, 1])

    private static func packageArguments(_ command: String, _ names: [String], _ kind: BrewPackageKind?) throws
        -> [String]
    {
        if let invalid = names.first(where: { !BrewValidation.isValidPackageName($0) }) {
            throw BrewError.invalidInput(invalid)
        }
        return [command] + (kind.map { [$0.flag] } ?? []) + names
    }
}
