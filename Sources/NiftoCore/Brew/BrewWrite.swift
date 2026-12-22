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
    /// Homebrew's analytics setting (`brew analytics`).
    public static let analytics = Self(rawValue: 1 << 4)
    /// What a search finds, and which of the packages it found are installed.
    public static let search = Self(rawValue: 1 << 5)
    /// The formulae's background services: loaded, registered, running (`brew services`).
    public static let services = Self(rawValue: 1 << 6)
    /// The sources (taps) and what brew trusts in them.
    public static let taps = Self(rawValue: 1 << 7)
}

/// A brew command whose output the user follows live, with what it changes.
///
/// Values only: building one checks every name and address (`BrewValidation`, `BrewTapName`), so
/// a refused one never reaches brew. Running it is the session's job.
public struct BrewWrite: Sendable, Equatable {
    /// What the command does, in the user's terms, so the app can name it ("Stop upgrading
    /// node?") without reading brew's arguments. The kind matters when a command stops halfway:
    /// a formula keeps its old version, a cask may be left without its app.
    public enum Action: Sendable, Equatable {
        /// No names: every outdated package. No kind: formulae and casks.
        case upgrade([String], BrewPackageKind?)
        case install(String, BrewPackageKind)
        case uninstall([String])
        case pin
        case unpin
        case cleanup
        case autoremove
        case update
        case doctor
        /// Turns Homebrew's analytics on or off.
        case setAnalytics
        /// Starts, stops or registers the services of these formulae.
        case service(BrewServiceCommand, [String])
        /// The source's name.
        case addSource(String)
        case removeSource(String)
        case trust
        case untrust
        case untrustDefaultAddress

        /// A command about a source or about trust itself: brew may then find other packages. Installing or
        /// uninstalling a package may change them too (`packagesAndSources`), but does not count here.
        public var isSourceChange: Bool {
            switch self {
            case .addSource, .removeSource, .trust, .untrust, .untrustDefaultAddress: true
            case .upgrade, .install, .uninstall, .pin, .unpin, .cleanup, .autoremove, .update, .doctor,
                .setAnalytics, .service:
                false
            }
        }
    }

    public let action: Action
    public let arguments: [String]
    public let changes: BrewArea
    /// Exit codes that mean a normal outcome: `brew doctor` exits with 1 when it has warnings.
    public let acceptedExitCodes: Set<Int32>

    /// The command as the user would type it, shown above its output.
    public var commandLine: String { (["brew"] + arguments).joined(separator: " ") }

    private init(
        _ action: Action, _ arguments: [String], changes: BrewArea, acceptedExitCodes: Set<Int32> = [0]
    ) {
        self.action = action
        self.arguments = arguments
        self.changes = changes
        self.acceptedExitCodes = acceptedExitCodes
    }

    /// What a command that installs, removes or hides packages can change. The sources too: installing
    /// "user/repo/name" adds its source and trusts the package, and uninstalling a package may remove
    /// its own trust entry (`cmd/install.rb:194-195`, `cmd/uninstall.rb:157-162`, Homebrew 7.0.21).
    private static let packagesAndSources: BrewArea = [
        .packages, .outdated, .maintenance, .search, .services, .taps,
    ]

    /// Upgrades the named packages, or every outdated one when `names` is empty.
    /// The old versions it leaves behind are then for cleanup to free.
    public static func upgrade(_ names: [String], kind: BrewPackageKind?) throws -> Self {
        let arguments = names.isEmpty ? ["upgrade"] : try packageArguments("upgrade", names, kind)
        return Self(.upgrade(names, kind), arguments, changes: packagesAndSources)
    }

    /// The new package may need a dependency cleanup listed as unused: it no longer is.
    public static func install(_ name: String, kind: BrewPackageKind) throws -> Self {
        Self(.install(name, kind), try packageArguments("install", [name], kind), changes: packagesAndSources)
    }

    /// `ignoringDependencies`: remove a formula even though other installed ones need it.
    /// Only after the user confirmed it, knowing which ones. Removing a package can leave
    /// dependencies nothing uses any more: they stay installed (`HOMEBREW_NO_AUTOREMOVE`, see
    /// `BrewClient.environment`), and Clean Up lists them.
    public static func uninstall(
        _ names: [String], kind: BrewPackageKind, ignoringDependencies: Bool = false
    ) throws -> Self {
        let arguments = try packageArguments("uninstall", nonEmpty(names), kind)
        return Self(
            .uninstall(names),
            ignoringDependencies ? arguments + ["--ignore-dependencies"] : arguments,
            changes: packagesAndSources)
    }

    /// Keeps the packages at their installed version: `brew upgrade` skips them, so they leave
    /// the list of updates. A cask whose app updates itself can still change version.
    public static func pin(_ names: [String], kind: BrewPackageKind) throws -> Self {
        Self(.pin, try packageArguments("pin", nonEmpty(names), kind), changes: [.packages, .outdated])
    }

    /// Lets `brew upgrade` upgrade the packages again: their update comes back in the list.
    public static func unpin(_ names: [String], kind: BrewPackageKind) throws -> Self {
        Self(.unpin, try packageArguments("unpin", nonEmpty(names), kind), changes: [.packages, .outdated])
    }

    /// Removes old versions and the cache; `pruneAllCache`: every downloaded file too.
    public static func cleanup(pruneAllCache: Bool) -> Self {
        Self(.cleanup, pruneAllCache ? ["cleanup", "--prune=all"] : ["cleanup"], changes: .maintenance)
    }

    /// Uninstalls the unused dependencies the cleanup analysis listed (`brew autoremove
    /// --dry-run`), by name, rather than `brew autoremove`, which removes whatever it finds
    /// now. A name that a package installed since needs again is refused by brew's dependents
    /// check ("required by", exit 1). Short names: the Cellar's folder and the service are
    /// named after them, and brew cannot resolve a tap name once its tap is gone
    /// (`formulary.rb`, `to_rack`).
    public static func removeUnused(_ names: [String]) throws -> Self {
        Self(
            .autoremove, try packageArguments("uninstall", nonEmpty(names).map(BrewPackageRef.shortName), .formula),
            changes: packagesAndSources)
    }

    /// Updates Homebrew, its catalogue and the sources: the list of updates is measured against them,
    /// and they may hide an installed package or show it again.
    public static let update = Self(
        .update, ["update"], changes: [.homebrew, .outdated, .search, .packages, .taps])

    /// Checks the installation. Changes nothing, but its report is read in the output panel,
    /// so it runs there like the other commands, one at a time.
    public static let doctor = Self(.doctor, ["doctor"], changes: [], acceptedExitCodes: [0, 1])

    /// Turns Homebrew's anonymous analytics (`BrewAnalytics`) on or off.
    public static func analytics(enabled: Bool) -> Self {
        Self(.setAnalytics, ["analytics", enabled ? "on" : "off"], changes: .analytics)
    }

    /// A `brew services` command on the services of these formulae (their names, without tap).
    public static func service(_ command: BrewServiceCommand, _ names: [String]) throws -> Self {
        if let invalid = try nonEmpty(names).first(where: { !BrewValidation.isValidPackageName($0) }) {
            throw BrewError.invalidInput(invalid)
        }
        return Self(.service(command, names), command.arguments + names, changes: .services)
    }

    // MARK: Sources

    /// Adds a source: `name` alone means its default GitHub address.
    ///
    /// Refuses homebrew/core and homebrew/cask, which brew reads without `brew tap` by default, and the
    /// official ones Homebrew retired: `brew tap` would stop on each. It may refuse others itself.
    public static func addSource(_ name: String, remote: String?) throws -> Self {
        let name = try sourceName(name)
        guard !BrewTapName.retiredOfficial.contains(BrewTapName.canonical(name)) else {
            throw BrewError.invalidInput(name)
        }
        if let remote, !BrewTapName.isValidRemote(remote) { throw BrewError.invalidInput(remote) }
        return Self(
            .addSource(name), ["tap", name] + (remote.map { [$0] } ?? []), changes: [.taps, .packages, .search])
    }

    /// Removes a source. brew keeps what the user trusted in it: `untrust` comes first, while brew can
    /// still read the source's address.
    public static func removeSource(_ name: String) throws -> Self {
        let name = try sourceName(name)
        return Self(.removeSource(name), ["untap", name], changes: packagesAndSources)
    }

    /// Lets brew read a source, or one package of it. brew hides the installed packages it does not trust.
    public static func trust(_ target: BrewTrustTarget) -> Self {
        Self(.trust, ["trust", target.flag, target.name], changes: packagesAndSources)
    }

    /// Stops trusting a source and its packages, as trusted under its current address, or one package.
    public static func untrust(_ target: BrewTrustTarget) -> Self {
        Self(.untrust, ["untrust", target.flag, target.name], changes: packagesAndSources)
    }

    /// Stops trusting what was trusted while the source was on its default GitHub address.
    ///
    /// Once the source is on another address, `untrust` with its name only finds what was trusted under
    /// that address (`tap.rb:1012-1017`, Homebrew 7.0.21). Given the GitHub address, brew turns it back into the name.
    public static func untrustDefaultAddress(ofSource name: String) throws -> Self {
        guard BrewTapName.isValid(name) else { throw BrewError.invalidInput(name) }
        let address = "https://github.com/" + BrewTapName.canonical(name).replacing("/", with: "/homebrew-")
        return Self(.untrustDefaultAddress, ["untrust", "--tap", address], changes: packagesAndSources)
    }

    /// The name, once checked. homebrew/core and homebrew/cask are not sources the user adds or removes.
    private static func sourceName(_ name: String) throws -> String {
        guard BrewTapName.isValid(name), !BrewTapName.isCoreTap(name) else { throw BrewError.invalidInput(name) }
        return name
    }

    /// These commands need at least one name: an empty list is refused before brew runs.
    private static func nonEmpty(_ names: [String]) throws -> [String] {
        guard !names.isEmpty else { throw BrewError.invalidInput("") }
        return names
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
