// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewError: Error, Sendable {
    /// brew exited with a non-zero code.
    case commandFailed(exitCode: Int32, errorOutput: String, hint: BrewFailureHint?)
    /// A package name or query was refused by `BrewValidation`.
    case invalidInput(String)
}

/// Talks to the `brew` command-line tool. Uses JSON output when brew offers it.
public struct BrewClient: Sendable {

    /// Where Homebrew installs itself: Apple Silicon first, then Intel.
    public static let knownLocations = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    /// Finds brew in its standard locations. `fileExists` is injectable for tests.
    public static func locate(
        fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Self? {
        knownLocations.first(where: fileExists).map { Self(executable: URL(fileURLWithPath: $0)) }
    }

    /// Environment for brew: a GUI app has a minimal PATH, and brew must not
    /// auto-update, print hints or colors, or wait for keyboard input.
    public var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let brewBin = executable.deletingLastPathComponent().path
        env["PATH"] = "\(brewBin):/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["NONINTERACTIVE"] = "1"
        return env
    }

    // MARK: Generic

    /// Runs `brew <arguments>`. Throws `BrewError.commandFailed` when the exit code is not
    /// in `acceptedExitCodes`. Some commands use a non-zero code for a normal outcome:
    /// `brew doctor` exits with 1 when it has warnings.
    @discardableResult
    public func run(
        _ arguments: [String],
        acceptedExitCodes: Set<Int32> = [0],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandResult {
        let result = try await CommandRunner.run(
            executable: executable,
            arguments: arguments,
            environment: environment,
            onOutput: onOutput
        )
        guard acceptedExitCodes.contains(result.exitCode) else {
            throw BrewError.commandFailed(
                exitCode: result.exitCode,
                errorOutput: result.standardError,
                hint: BrewFailureHint.detect(in: result.standardError + result.standardOutput)
            )
        }
        return result
    }

    // MARK: Reading

    public func version() async throws -> String {
        let output = try await run(["--version"]).standardOutput
        return output.split(whereSeparator: \.isNewline).first.map(String.init) ?? output
    }

    public func installedPackages() async throws -> [BrewPackage] {
        let output = try await run(["info", "--json=v2", "--installed"]).standardOutput
        return try BrewParser.installedPackages(from: Data(output.utf8))
    }

    public func outdatedPackages() async throws -> [BrewOutdatedPackage] {
        let output = try await run(["outdated", "--json=v2"]).standardOutput
        return try BrewParser.outdatedPackages(from: Data(output.utf8))
    }

    public func search(_ query: String) async throws -> BrewSearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard BrewValidation.isValidSearchQuery(trimmed) else { throw BrewError.invalidInput(query) }
        async let formulae = searchNames(trimmed, kind: .formula)
        async let casks = searchNames(trimmed, kind: .cask)
        return try await BrewSearchResults(formulae: formulae, casks: casks)
    }

    private func searchNames(_ query: String, kind: BrewPackageKind) async throws -> [String] {
        do {
            let output = try await run(["search", kind.flag, query]).standardOutput
            return BrewParser.searchResults(from: output)
        } catch BrewError.commandFailed(_, _, .notFound) {
            return []
        }
    }

    /// Details of packages found by a search (one call for all), to show their description
    /// and version before they are installed.
    public func packages(named names: [String], kind: BrewPackageKind) async throws -> [BrewPackage] {
        guard !names.isEmpty else { return [] }
        guard names.allSatisfy(BrewValidation.isValidPackageName) else { throw BrewError.invalidInput("names") }
        let output = try await run(["info", "--json=v2", kind.flag] + names).standardOutput
        return try BrewParser.installedPackages(from: Data(output.utf8))
    }

    /// Installed formulae that need this one (`brew uses --installed`): removing it could
    /// break them. Same output as a search: one name per line.
    public func dependents(of name: String) async throws -> [String] {
        guard BrewValidation.isValidPackageName(name) else { throw BrewError.invalidInput(name) }
        let output = try await run(["uses", "--installed", "--formula", name]).standardOutput
        return BrewParser.searchResults(from: output)
    }

    public func cleanupPreview() async throws -> BrewCleanupPreview {
        let output = try await run(["cleanup", "--dry-run"])
        return BrewParser.cleanupPreview(from: output.standardOutput + "\n" + output.standardError)
    }

    public func autoremovePreview() async throws -> [String] {
        let output = try await run(["autoremove", "--dry-run"])
        return BrewParser.autoremovePreview(from: output.standardOutput + "\n" + output.standardError)
    }

    // MARK: Argument builders for actions (streamed by the caller)

    /// Upgrades the named packages, or every outdated one when `names` is empty.
    public static func upgradeArguments(_ names: [String], kind: BrewPackageKind?) throws -> [String] {
        guard !names.isEmpty else { return ["upgrade"] }
        return try packageArguments("upgrade", names, kind)
    }

    public static func installArguments(_ name: String, kind: BrewPackageKind) throws -> [String] {
        try packageArguments("install", [name], kind)
    }

    /// `ignoringDependencies`: remove a formula even though other installed ones need it.
    /// Only after the user confirmed it, knowing which ones.
    public static func uninstallArguments(
        _ names: [String], kind: BrewPackageKind, ignoringDependencies: Bool = false
    ) throws -> [String] {
        guard !names.isEmpty else { throw BrewError.invalidInput("") }
        let arguments = try packageArguments("uninstall", names, kind)
        return ignoringDependencies ? arguments + ["--ignore-dependencies"] : arguments
    }

    public static func cleanupArguments(pruneAllCache: Bool) -> [String] {
        pruneAllCache ? ["cleanup", "--prune=all"] : ["cleanup"]
    }

    private static func packageArguments(_ command: String, _ names: [String], _ kind: BrewPackageKind?) throws
        -> [String]
    {
        if let invalid = names.first(where: { !BrewValidation.isValidPackageName($0) }) {
            throw BrewError.invalidInput(invalid)
        }
        return [command] + (kind.map { [$0.flag] } ?? []) + names
    }
}

extension BrewClient {
    /// Homebrew's prefix (`/opt/homebrew`), from where brew is.
    public var prefix: URL { executable.deletingLastPathComponent().deletingLastPathComponent() }

    /// When Homebrew was last updated (`brew update`, by Nifto or in Terminal): each update
    /// fetches Homebrew's git repository, which rewrites `.git/FETCH_HEAD`. The repository is
    /// the prefix on Apple Silicon, `<prefix>/Homebrew` on Intel. `nil` if never updated.
    public var lastUpdate: Date? {
        [prefix, prefix.appending(path: "Homebrew")].lazy
            .map { $0.appending(path: ".git/FETCH_HEAD") }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .first
    }

    /// Disk space a package takes: its folder in the Cellar or the Caskroom, plus a cask's apps.
    /// Walks the files, so it can take a moment for a large app: call it off the main thread.
    public func diskUsage(of package: BrewPackage) -> Int64 {
        let shortName = package.name.split(separator: "/").last.map(String.init) ?? package.name
        let folder = prefix.appending(path: package.kind == .formula ? "Cellar" : "Caskroom").appending(
            path: shortName)
        return ([folder] + package.appPaths.map { URL(filePath: $0) }).reduce(0) { $0 + DiskUsage.size(of: $1) }
    }
}

/// Size of files on disk.
public enum DiskUsage {
    /// Allocated size of a file, or of a folder and everything in it. 0 if it does not exist.
    public static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}
