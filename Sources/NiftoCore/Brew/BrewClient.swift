// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum BrewError: Error, Sendable {
    case commandFailed(exitCode: Int32, errorOutput: String, hint: BrewFailureHint?)
    case invalidInput(String)
    case timedOut
}

public struct BrewClient: Sendable {

    public static let knownLocations = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    public let executable: URL
    private let readTimeLimit: Duration

    public init(executable: URL, readTimeLimit: Duration = .seconds(120)) {
        self.executable = executable
        self.readTimeLimit = readTimeLimit
    }

    public static func locate(
        fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Self? {
        knownLocations.first(where: fileExists).map { Self(executable: URL(fileURLWithPath: $0)) }
    }

    public var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let brewBin = executable.deletingLastPathComponent().path
        env["PATH"] = "\(brewBin):/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["NONINTERACTIVE"] = "1"
        // Without it, uninstall and cleanup (which install and upgrade run when it is due) also remove the formulae
        // nothing needs any more, and do not stop their services (`cmd/uninstall.rb:168`, `cleanup.rb:466`,
        // Homebrew 7.0.21).
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        return env
    }

    /// `brew config` does not tell a variable of a brew.env file from one brew was started with: Nifto's own would pass
    /// for the user's (Homebrew 7.0.21).
    var configEnvironment: [String: String] {
        environment.filter { ["PATH", "HOME", "NONINTERACTIVE"].contains($0.key) }
    }

    // MARK: Generic

    @discardableResult
    public func run(
        _ arguments: [String],
        acceptedExitCodes: Set<Int32> = [0],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandResult {
        try await run(arguments, in: environment, acceptedExitCodes: acceptedExitCodes, onOutput: onOutput)
    }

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

    /// Returns once brew has ended, stopped or not.
    func read(_ arguments: [String], in environment: [String: String]? = nil) async throws -> CommandResult {
        try await withThrowingTaskGroup { group in
            group.addTask { try await run(arguments, in: environment ?? self.environment) }
            group.addTask {
                // The default clock also counts the time the Mac is asleep, when brew does not run.
                try await Task.sleep(for: readTimeLimit, clock: .suspending)
                throw BrewError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    public func version() async throws -> String {
        let output = try await read(["--version"]).standardOutput
        return output.split(whereSeparator: \.isNewline).first.map(String.init) ?? output
    }

    public func analytics() async throws -> BrewAnalytics? {
        async let state = read(["analytics", "state"]).standardOutput
        async let config = read(["config"]).standardOutput
        return try await BrewParser.analytics(state: state, config: config)
    }

    public func envSettings() async throws -> BrewEnvSettings {
        let output = try await read(["config"], in: configEnvironment).standardOutput
        return BrewParser.envSettings(fromConfig: output)
    }

    public func installedPackages() async throws -> [BrewPackage] {
        let output = try await read(["info", "--json=v2", "--installed"]).standardOutput
        return try BrewParser.installedPackages(from: Data(output.utf8))
    }

    /// `list --json` is not enough: it lacks `registered`, `loaded` and the log paths (Homebrew 7.0.21).
    public func services() async throws -> [BrewService] {
        let output = try await read(["services", "info", "--all", "--json"]).standardOutput
        return try BrewParser.services(from: Data(output.utf8))
    }

    /// Without `HOMEBREW_NO_GITHUB_API`, brew asks GitHub whether each third-party source on its default address is
    /// private, about 1 s in all (`tap.rb:494-510`, Homebrew 7.0.21).
    public func taps() async throws -> [BrewTap] {
        let output = try await read(
            ["tap-info", "--json", "--installed"],
            in: environment.merging(["HOMEBREW_NO_GITHUB_API": "1"]) { _, new in new }
        ).standardOutput
        return try BrewParser.taps(from: Data(output.utf8))
    }

    /// `nil` only when this brew has no `trust` command. Any other failure throws, as with Homebrew 5.1.15, whose
    /// `trust` has no `--json` option.
    public func trustList() async throws -> BrewTrustList? {
        do {
            let output = try await read(["trust", "--json=v1"]).standardOutput
            return try BrewParser.trustList(from: Data(output.utf8))
        } catch BrewError.commandFailed(_, let errorOutput, _)
            where errorOutput.contains("Unknown command: brew trust")
        {
            return nil
        }
    }

    public func listedPackages() async throws -> [BrewPackageKind: [String]] {
        async let formulae = read(["list", "--formula", "--full-name", "-1"]).standardOutput
        async let casks = read(["list", "--cask", "--full-name", "-1"]).standardOutput
        return try await [
            .formula: BrewParser.names(from: formulae), .cask: BrewParser.names(from: casks),
        ]
    }

    /// `brew info` skips, without a word, the packages it refuses to load (Homebrew 7.0.21).
    public func hiddenPackages(
        listed: [BrewPackageKind: [String]], loaded: [BrewPackage]
    ) async throws -> [BrewHiddenPackage] {
        var hidden: [BrewHiddenPackage] = []
        var hasTimedOut = false
        for kind in BrewPackageKind.allCases {
            let missing = BrewHiddenPackage.missingNames(
                listed: listed[kind] ?? [], loaded: loaded.filter { $0.kind == kind }
            )
            .filter(BrewValidation.isValidPackageName)
            for name in missing {
                var reason: String?
                do {
                    // After one limit, the others are named without waiting for a limit each.
                    if !hasTimedOut {
                        _ = try await read(["info", "--json=v2", kind.flag, name])
                        continue
                    }
                } catch BrewError.commandFailed(_, let errorOutput, _) {
                    reason = BrewParser.errorReason(from: errorOutput)
                } catch BrewError.timedOut {
                    hasTimedOut = true
                }
                hidden.append(BrewHiddenPackage(ref: BrewPackageRef(name: name, kind: kind), reason: reason))
            }
        }
        return hidden
    }

    /// A source's address may hold a password or a token: remove it before the text is shown, logged or saved.
    public func dumpBrewfile() async throws -> String {
        try await read(["bundle", "dump", "--file=-", "--formula", "--cask", "--tap"]).standardOutput
    }

    public func outdatedPackages() async throws -> [BrewOutdatedPackage] {
        let output = try await read(["outdated", "--json=v2"]).standardOutput
        return try BrewParser.outdatedPackages(from: Data(output.utf8))
    }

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
        // `--desc` exits 0 with only a header when nothing matches; a name search fails instead (Homebrew 7.0.22).
        if inDescriptions {
            let output = try await read(["search", "--desc", kind.flag, query]).standardOutput
            return BrewParser.descriptionSearchNames(from: output)
        }
        do {
            let output = try await read(["search", kind.flag, query]).standardOutput
            return BrewParser.names(from: output)
        } catch BrewError.commandFailed(_, _, .notFound) {
            return []
        }
    }

    public func packages(named names: [String], kind: BrewPackageKind) async throws -> [BrewPackage] {
        guard !names.isEmpty else { return [] }
        guard names.allSatisfy(BrewValidation.isValidPackageName) else { throw BrewError.invalidInput("names") }
        let output = try await read(["info", "--json=v2", kind.flag] + names).standardOutput
        return try BrewParser.installedPackages(from: Data(output.utf8))
    }

    /// One kind at a time: brew prints names only, and a formula and a cask may share one
    /// (Homebrew 7.0.21).
    public func dependents(of name: String, kind: BrewPackageKind) async throws -> [BrewPackageRef] {
        guard BrewValidation.isValidPackageName(name) else { throw BrewError.invalidInput(name) }
        let output = try await read(["uses", "--installed", kind.flag, name]).standardOutput
        return BrewParser.names(from: output).map { BrewPackageRef(name: $0, kind: kind) }
    }

    public func cleanupPreview(pruneAll: Bool = false) async throws -> BrewCleanupPreview {
        let output = try await read(["cleanup", "--dry-run"] + (pruneAll ? ["--prune=all"] : []))
        return BrewParser.cleanupPreview(from: output.standardOutput + "\n" + output.standardError)
    }

    public func autoremovePreview() async throws -> [String] {
        let output = try await read(["autoremove", "--dry-run"])
        return BrewParser.autoremovePreview(from: output.standardOutput + "\n" + output.standardError)
    }
}

extension BrewClient {
    public var prefix: URL { executable.deletingLastPathComponent().deletingLastPathComponent() }

    /// brew reads `~/.homebrew` unless one of these variables is set and not empty (`bin/brew:168-176`,
    /// Homebrew 7.0.21), and an app opened from the Finder does not get those of `.zshrc`: Nifto cannot tell which list
    /// brew uses in Terminal.
    public static func hasTwoTrustLists(
        home: URL, environment: [String: String], fileExists: (String) -> Bool
    ) -> Bool {
        let variables = ["XDG_CONFIG_HOME", "HOMEBREW_XDG_CONFIG_HOME"]
        guard variables.allSatisfy({ environment[$0, default: ""].isEmpty }) else { return false }
        return [".homebrew/trust.json", ".config/homebrew/trust.json"]
            .allSatisfy { fileExists(home.appending(path: $0).path) }
    }

    /// Reads the size of every file, which takes a moment for a large app: not on the main thread.
    public func diskUsage(of package: BrewPackage) -> Int64 {
        let root = prefix.appending(path: package.kind == .formula ? "Cellar" : "Caskroom")
        // A renamed formula's folder may keep its former name.
        let folders = Set(([package.name] + package.details.formerNames).map(BrewPackageRef.shortName))
            .map { root.appending(path: $0) }
        return (folders + package.appPaths.map { URL(filePath: $0) }).reduce(0) { $0 + DiskUsage.size(of: $1) }
    }
}

public enum DiskUsage {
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
            if Task.isCancelled { return total }
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}
