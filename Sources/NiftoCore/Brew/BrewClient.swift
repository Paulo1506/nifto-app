// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewError: Error, Sendable {
    /// brew exited with a non-zero code.
    case commandFailed(exitCode: Int32, errorOutput: String, hint: BrewFailureHint?)
    /// A package name or query was refused by `BrewValidation`.
    case invalidInput(String)
}

/// Talks to the `brew` command-line tool. Uses JSON output when brew offers it.
///
/// Its async functions run off the main actor, even when the app calls them from it: this
/// target sets no default isolation (see `Package.swift`). The app relies on it to parse
/// brew's answers without blocking the interface.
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
    ///
    /// Nor remove dependencies on its own: `brew uninstall` and `brew cleanup` remove the
    /// formulae nothing needs any more unless `HOMEBREW_NO_AUTOREMOVE` is set
    /// (`cmd/uninstall.rb:168`, `cleanup.rb:466`), and so does the cleanup that install, upgrade
    /// and reinstall run when none ran for 30 days (`install.rb:348`, `cleanup.rb:422`); none of
    /// them stops their services.
    /// Only Clean Up removes them, after its confirmation named them (`BrewWrite.removeUnused`).
    public var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let brewBin = executable.deletingLastPathComponent().path
        env["PATH"] = "\(brewBin):/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["NONINTERACTIVE"] = "1"
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        return env
    }

    /// Environment for reading the user's own settings (`envSettings()`). `brew config` does not tell a variable of a
    /// brew.env file from one brew was started with: with `environment`, it lists Nifto's own as the user's.
    var configEnvironment: [String: String] {
        environment.filter { ["PATH", "HOME", "NONINTERACTIVE"].contains($0.key) }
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
        try await run(arguments, in: environment, acceptedExitCodes: acceptedExitCodes, onOutput: onOutput)
    }

    /// The same, with these variables only.
    private func run(
        _ arguments: [String],
        in environment: [String: String],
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

    /// Homebrew's analytics setting. `nil` when brew's answer is not one Nifto knows.
    public func analytics() async throws -> BrewAnalytics? {
        async let state = run(["analytics", "state"]).standardOutput
        async let config = run(["config"]).standardOutput
        return try await BrewParser.analytics(state: state, config: config)
    }

    /// The Homebrew settings the user set in the brew.env files (`brew config`, about 0.4 s).
    public func envSettings() async throws -> BrewEnvSettings {
        let output = try await run(["config"], in: configEnvironment).standardOutput
        return BrewParser.envSettings(fromConfig: output)
    }

    public func installedPackages() async throws -> [BrewPackage] {
        let output = try await run(["info", "--json=v2", "--installed"]).standardOutput
        return try BrewParser.installedPackages(from: Data(output.utf8))
    }

    /// The services of the installed formulae (`brew services info --all --json`, about 0.35 s).
    /// `list --json` is not enough: it lacks `registered`, `loaded` and the log paths.
    public func services() async throws -> [BrewService] {
        let output = try await run(["services", "info", "--all", "--json"]).standardOutput
        return try BrewParser.services(from: Data(output.utf8))
    }

    /// The installed sources (`brew tap-info --json --installed`, about 0.4 s).
    ///
    /// Without `HOMEBREW_NO_GITHUB_API`, brew asks the GitHub API whether each third-party source on its default
    /// address is private (`tap.rb:494-510`, Homebrew 7.0.21), about 1 s in all, for an answer Nifto does not read.
    public func taps() async throws -> [BrewTap] {
        let output = try await run(
            ["tap-info", "--json", "--installed"],
            in: environment.merging(["HOMEBREW_NO_GITHUB_API": "1"]) { _, new in new }
        ).standardOutput
        return try BrewParser.taps(from: Data(output.utf8))
    }

    /// The packages trusted one by one (`brew trust --json=v1`). nil only when this brew has no `trust` command;
    /// any other failure throws. That includes Homebrew 5.1.15, whose `trust` has no `--json` option (6.0.0 adds it).
    public func trustList() async throws -> BrewTrustList? {
        do {
            let output = try await run(["trust", "--json=v1"]).standardOutput
            return try BrewParser.trustList(from: Data(output.utf8))
        } catch BrewError.commandFailed(_, let errorOutput, _)
            where errorOutput.contains("Unknown command: brew trust")
        {
            return nil
        }
    }

    /// Names of the installed packages, by kind, as `brew list` gives them. It reads the
    /// Cellar and the Caskroom, so it also has the packages `installedPackages()` leaves out.
    public func listedPackages() async throws -> [BrewPackageKind: [String]] {
        async let formulae = run(["list", "--formula", "--full-name", "-1"]).standardOutput
        async let casks = run(["list", "--cask", "--full-name", "-1"]).standardOutput
        return try await [
            .formula: BrewParser.names(from: formulae), .cask: BrewParser.names(from: casks),
        ]
    }

    /// Installed packages that `installedPackages()` left out, with brew's reason. brew skips,
    /// without a word, the packages it refuses to load (from an untrusted tap, or renamed into
    /// one). A name brew can describe after all (installed in between) is not hidden.
    public func hiddenPackages(
        listed: [BrewPackageKind: [String]], loaded: [BrewPackage]
    ) async throws -> [BrewHiddenPackage] {
        var hidden: [BrewHiddenPackage] = []
        for kind in BrewPackageKind.allCases {
            let missing = BrewHiddenPackage.missingNames(
                listed: listed[kind] ?? [], loaded: loaded.filter { $0.kind == kind }
            )
            .filter(BrewValidation.isValidPackageName)
            for name in missing {
                let result = try await CommandRunner.run(
                    executable: executable, arguments: ["info", "--json=v2", kind.flag, name], environment: environment)
                guard result.exitCode != 0 else { continue }
                hidden.append(
                    BrewHiddenPackage(
                        ref: BrewPackageRef(name: name, kind: kind),
                        reason: BrewParser.errorReason(from: result.standardError)))
            }
        }
        return hidden
    }

    public func outdatedPackages() async throws -> [BrewOutdatedPackage] {
        let output = try await run(["outdated", "--json=v2"]).standardOutput
        return try BrewParser.outdatedPackages(from: Data(output.utf8))
    }

    /// Package names brew finds for `query`, by name and by description, to find a package by
    /// what it does. `brew search` looks at formula names and aliases, cask tokens and close
    /// spellings; `brew search --desc` at formula descriptions, cask app names and descriptions.
    /// Four commands in parallel.
    public func search(_ query: String) async throws -> BrewSearchMatches {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard BrewValidation.isValidSearchQuery(trimmed) else { throw BrewError.invalidInput(query) }
        async let names = searchBothKinds(trimmed, inDescriptions: false)
        async let descriptions = searchBothKinds(trimmed, inDescriptions: true)
        return try await BrewSearchMatches(byName: names, byDescription: descriptions)
    }

    private func searchBothKinds(_ query: String, inDescriptions: Bool) async throws -> BrewSearchResults {
        async let formulae = searchNames(query, kind: .formula, inDescriptions: inDescriptions)
        async let casks = searchNames(query, kind: .cask, inDescriptions: inDescriptions)
        return try await BrewSearchResults(formulae: formulae, casks: casks)
    }

    private func searchNames(_ query: String, kind: BrewPackageKind, inDescriptions: Bool) async throws -> [String] {
        // `--desc` exits 0 with only a header when nothing matches; a name search fails instead.
        if inDescriptions {
            let output = try await run(["search", "--desc", kind.flag, query]).standardOutput
            return BrewParser.descriptionSearchNames(from: output)
        }
        do {
            let output = try await run(["search", kind.flag, query]).standardOutput
            return BrewParser.names(from: output)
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

    /// Installed packages of one kind that need this formula (`brew uses --installed`): removing it could
    /// break them. One kind at a time: brew prints names only, and a formula and a cask may share one.
    public func dependents(of name: String, kind: BrewPackageKind) async throws -> [BrewPackageRef] {
        guard BrewValidation.isValidPackageName(name) else { throw BrewError.invalidInput(name) }
        let output = try await run(["uses", "--installed", kind.flag, name]).standardOutput
        return BrewParser.names(from: output).map { BrewPackageRef(name: $0, kind: kind) }
    }

    /// What `brew cleanup` would remove; `pruneAll`: every downloaded file too (`--prune=all`).
    public func cleanupPreview(pruneAll: Bool = false) async throws -> BrewCleanupPreview {
        let output = try await run(["cleanup", "--dry-run"] + (pruneAll ? ["--prune=all"] : []))
        return BrewParser.cleanupPreview(from: output.standardOutput + "\n" + output.standardError)
    }

    public func autoremovePreview() async throws -> [String] {
        let output = try await run(["autoremove", "--dry-run"])
        return BrewParser.autoremovePreview(from: output.standardOutput + "\n" + output.standardError)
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

    /// Whether both places brew may keep its trust list in hold one, while no variable tells which one brew uses in
    /// Terminal. brew reads `~/.homebrew` unless `XDG_CONFIG_HOME` or `HOMEBREW_XDG_CONFIG_HOME` is set and not empty
    /// (`bin/brew:168-176`, Homebrew 7.0.21), and an app opened from the Finder does not get those of `.zshrc`.
    /// The files are not read.
    public static func hasTwoTrustLists(
        home: URL, environment: [String: String], fileExists: (String) -> Bool
    ) -> Bool {
        let variables = ["XDG_CONFIG_HOME", "HOMEBREW_XDG_CONFIG_HOME"]
        guard variables.allSatisfy({ environment[$0, default: ""].isEmpty }) else { return false }
        return [".homebrew/trust.json", ".config/homebrew/trust.json"]
            .allSatisfy { fileExists(home.appending(path: $0).path) }
    }

    /// Disk space a package takes: its folder in the Cellar or the Caskroom (under its name or
    /// a former one, which a renamed formula's folder may keep), plus a cask's apps.
    /// Walks the files, so it can take a moment for a large app: call it off the main thread.
    public func diskUsage(of package: BrewPackage) -> Int64 {
        let root = prefix.appending(path: package.kind == .formula ? "Cellar" : "Caskroom")
        let folders = Set(([package.name] + package.details.formerNames).map(BrewPackageRef.shortName))
            .map { root.appending(path: $0) }
        return (folders + package.appPaths.map { URL(filePath: $0) }).reduce(0) { $0 + DiskUsage.size(of: $1) }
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
            // A large app takes a while: stop when nobody waits for the answer any more.
            if Task.isCancelled { return total }
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}
