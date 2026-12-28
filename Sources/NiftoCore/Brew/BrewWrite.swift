// SPDX-License-Identifier: GPL-3.0-or-later

public struct BrewArea: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let packages = Self(rawValue: 1 << 0)
    public static let outdated = Self(rawValue: 1 << 1)
    public static let homebrew = Self(rawValue: 1 << 2)
    public static let maintenance = Self(rawValue: 1 << 3)
    public static let analytics = Self(rawValue: 1 << 4)
    public static let search = Self(rawValue: 1 << 5)
    public static let services = Self(rawValue: 1 << 6)
    public static let taps = Self(rawValue: 1 << 7)
}

public struct BrewWrite: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case upgrade([String], BrewPackageKind?)
        case install(String, BrewPackageKind)
        case uninstall([String])
        case pin
        case unpin
        case cleanup
        case autoremove
        case update
        case doctor
        case setAnalytics
        case service(BrewServiceCommand, [String])
        case addSource(String)
        case removeSource(String)
        case trust
        case untrust
        case untrustDefaultAddress

        /// Installing or uninstalling a package may change the sources too, but does not count here.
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
    public let acceptedExitCodes: Set<Int32>

    public var commandLine: String { (["brew"] + arguments).joined(separator: " ") }

    /// Private: a command is made only below, where its names and addresses are checked before brew gets them.
    private init(
        _ action: Action, _ arguments: [String], changes: BrewArea, acceptedExitCodes: Set<Int32> = [0]
    ) {
        self.action = action
        self.arguments = arguments
        self.changes = changes
        self.acceptedExitCodes = acceptedExitCodes
    }

    /// The sources too: installing "user/repo/name" adds its source and trusts the package, and uninstalling may remove
    /// its trust entry (`cmd/install.rb:194-195`, `cmd/uninstall.rb:157-162`, Homebrew 7.0.21).
    private static let packagesAndSources: BrewArea = [
        .packages, .outdated, .maintenance, .search, .services, .taps,
    ]

    /// No names: every outdated package.
    public static func upgrade(_ names: [String], kind: BrewPackageKind?) throws -> Self {
        let arguments = names.isEmpty ? ["upgrade"] : try packageArguments("upgrade", names, kind)
        return Self(.upgrade(names, kind), arguments, changes: packagesAndSources)
    }

    public static func install(_ name: String, kind: BrewPackageKind) throws -> Self {
        Self(.install(name, kind), try packageArguments("install", [name], kind), changes: packagesAndSources)
    }

    /// `ignoringDependencies` can break the packages that need these: only after the user confirmed it, knowing which.
    public static func uninstall(
        _ names: [String], kind: BrewPackageKind, ignoringDependencies: Bool = false
    ) throws -> Self {
        let arguments = try packageArguments("uninstall", nonEmpty(names), kind)
        return Self(
            .uninstall(names),
            ignoringDependencies ? arguments + ["--ignore-dependencies"] : arguments,
            changes: packagesAndSources)
    }

    public static func pin(_ names: [String], kind: BrewPackageKind) throws -> Self {
        Self(.pin, try packageArguments("pin", nonEmpty(names), kind), changes: [.packages, .outdated])
    }

    public static func unpin(_ names: [String], kind: BrewPackageKind) throws -> Self {
        Self(.unpin, try packageArguments("unpin", nonEmpty(names), kind), changes: [.packages, .outdated])
    }

    public static func cleanup(pruneAllCache: Bool) -> Self {
        Self(.cleanup, pruneAllCache ? ["cleanup", "--prune=all"] : ["cleanup"], changes: .maintenance)
    }

    /// By name, not `brew autoremove`, which removes whatever it finds now; brew refuses a name needed again since.
    /// Short names: brew cannot resolve a tap name once its tap is gone (`formulary.rb`, `to_rack`, Homebrew 7.0.21).
    public static func removeUnused(_ names: [String]) throws -> Self {
        Self(
            .autoremove, try packageArguments("uninstall", nonEmpty(names).map(BrewPackageRef.shortName), .formula),
            changes: packagesAndSources)
    }

    /// The packages too: the sources it updates may hide an installed one, or show it again.
    public static let update = Self(
        .update, ["update"], changes: [.homebrew, .outdated, .search, .packages, .taps])

    public static let doctor = Self(.doctor, ["doctor"], changes: [], acceptedExitCodes: [0, 1])

    public static func analytics(enabled: Bool) -> Self {
        Self(.setAnalytics, ["analytics", enabled ? "on" : "off"], changes: .analytics)
    }

    public static func service(_ command: BrewServiceCommand, _ names: [String]) throws -> Self {
        if let invalid = try nonEmpty(names).first(where: { !BrewValidation.isValidPackageName($0) }) {
            throw BrewError.invalidInput(invalid)
        }
        return Self(.service(command, names), command.arguments + names, changes: .services)
    }

    // MARK: Sources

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
    /// still read the source's address (Homebrew 7.0.21).
    public static func removeSource(_ name: String) throws -> Self {
        let name = try sourceName(name)
        return Self(.removeSource(name), ["untap", name], changes: packagesAndSources)
    }

    public static func trust(_ target: BrewTrustTarget) -> Self {
        Self(.trust, ["trust", target.flag, target.name], changes: packagesAndSources)
    }

    public static func untrust(_ target: BrewTrustTarget) -> Self {
        Self(.untrust, ["untrust", target.flag, target.name], changes: packagesAndSources)
    }

    /// Once the source is on another address, `untrust` with its name only finds what was trusted under that address
    /// (`tap.rb:1012-1017`, Homebrew 7.0.21). Given the GitHub address, brew turns it back into the name.
    public static func untrustDefaultAddress(ofSource name: String) throws -> Self {
        guard BrewTapName.isValid(name) else { throw BrewError.invalidInput(name) }
        let address = "https://github.com/" + BrewTapName.canonical(name).replacing("/", with: "/homebrew-")
        return Self(.untrustDefaultAddress, ["untrust", "--tap", address], changes: packagesAndSources)
    }

    private static func sourceName(_ name: String) throws -> String {
        guard BrewTapName.isValid(name), !BrewTapName.isCoreTap(name) else { throw BrewError.invalidInput(name) }
        return name
    }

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
