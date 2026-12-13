// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// brew's JSON outputs (`--json=v2`): the shapes Nifto reads, and the models made from them.
extension BrewParser {

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        /// `details` names what did not match, to diagnose a change in brew's JSON.
        case invalidJSON(details: String)

        public var description: String {
            switch self {
            case .invalidJSON(let details): "Unexpected JSON from brew: \(details)"
            }
        }
    }

    // MARK: Installed packages

    /// Parses `brew info --json=v2`, for installed packages (`--installed`) or named ones
    /// (search results, not installed: their installed version is "?").
    public static func installedPackages(from data: Data) throws -> [BrewPackage] {
        let dto = try decode(InfoDTO.self, from: data)
        return (dto.formulae.map(\.package) + dto.casks.map(\.package)).sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Keeps only http(s) links: a homepage written by a third-party tap must not open
    /// a local file or another app through its URL scheme.
    private static func webURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http", url.host() != nil
        else { return nil }
        return url
    }

    // MARK: Outdated packages

    /// Parses `brew outdated --json=v2`.
    public static func outdatedPackages(from data: Data) throws -> [BrewOutdatedPackage] {
        let dto = try decode(OutdatedDTO.self, from: data)
        let formulae = dto.formulae.map { $0.outdatedPackage(kind: .formula) }
        let casks = dto.casks.map { $0.outdatedPackage(kind: .cask) }
        return (formulae + casks).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: Services

    /// Parses `brew services info --all --json`: one entry per installed formula that has a
    /// service. `working_dir` and `command` are not kept (the first holds the user's home path).
    public static func services(from data: Data) throws -> [BrewService] {
        try decode([ServiceDTO].self, from: data).map(\.service)
    }

    // MARK: Decoding

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw ParseError.invalidJSON(details: "missing \(key.stringValue) at \(path(context))")
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            throw ParseError.invalidJSON(details: "wrong type at \(path(context))")
        } catch {
            throw ParseError.invalidJSON(details: "not valid JSON")
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    // MARK: JSON shapes

    private struct InfoDTO: Decodable {
        let formulae: [FormulaDTO]
        let casks: [CaskDTO]
    }

    private struct FormulaDTO: Decodable {
        struct Versions: Decodable { let stable: String? }
        struct Installed: Decodable {
            let version: String
            let installedOnRequest: Bool?
            /// Seconds since 1970.
            let time: Lenient<Double>?
            let runtimeDependencies: Lenient<[RuntimeDependencyDTO]>?

            /// What this install needs directly; brew also lists the dependencies of those.
            var directDependencies: [String]? {
                runtimeDependencies?.value?.filter { $0.declaredDirectly ?? true }.map(\.fullName)
            }
        }
        let name: String
        let fullName: String
        let desc: String?
        let homepage: String?
        let license: Lenient<String>?
        let caveats: Lenient<String>?
        let dependencies: Lenient<[String]>?
        let oldnames: Lenient<[String]>?
        let versions: Versions?
        let installed: [Installed]
        let pinned: Bool?

        /// The formula as the list shows it, from its last install: none means not installed
        /// (version "?"), and an install brew does not mark counts as requested by the user.
        var package: BrewPackage {
            let lastInstall = installed.last
            return BrewPackage(
                kind: .formula,
                name: fullName,
                displayName: name,
                summary: desc,
                installedVersion: lastInstall?.version ?? "?",
                latestVersion: versions?.stable,
                isPinned: pinned ?? false,
                installedOnRequest: lastInstall?.installedOnRequest ?? true,
                homepage: webURL(homepage),
                details: BrewPackageDetails(
                    license: nonEmpty(license?.value),
                    caveats: nonEmpty(caveats?.value),
                    dependencies: lastInstall?.directDependencies ?? dependencies?.value ?? [],
                    installedAt: lastInstall?.time?.value.map { Date(timeIntervalSince1970: $0) },
                    formerNames: oldnames?.value ?? []
                )
            )
        }
    }

    private struct CaskDTO: Decodable {
        let token: String
        let fullToken: String
        let name: [String]?
        let desc: String?
        let homepage: String?
        let version: String?
        let installed: String?
        let pinned: Lenient<Bool>?
        let caveats: Lenient<String>?
        let autoUpdates: Lenient<Bool>?
        let bundleShortVersion: Lenient<String>?
        /// Seconds since 1970.
        let installedTime: Lenient<Double>?
        let oldTokens: Lenient<[String]>?
        let dependsOn: Lenient<DependsOnDTO>?
        let artifacts: [ArtifactDTO]?

        /// The cask as the list shows it: named after its app, its installed version or else the
        /// one brew would install.
        var package: BrewPackage {
            BrewPackage(
                kind: .cask,
                name: fullToken,
                displayName: name?.first ?? token,
                summary: desc,
                installedVersion: installed ?? version ?? "?",
                latestVersion: version,
                isPinned: pinned?.value ?? false,
                installedOnRequest: true,
                homepage: webURL(homepage),
                appPaths: (artifacts ?? []).flatMap(\.appPaths),
                details: BrewPackageDetails(
                    caveats: nonEmpty(caveats?.value),
                    dependencies: dependsOn?.value?.formula ?? [],
                    installedAt: installedTime?.value.map { Date(timeIntervalSince1970: $0) },
                    updatesItself: autoUpdates?.value ?? false,
                    appVersion: nonEmpty(bundleShortVersion?.value),
                    formerNames: oldTokens?.value ?? []
                )
            )
        }
    }

    /// One entry of an install's `runtime_dependencies`.
    private struct RuntimeDependencyDTO: Decodable {
        let fullName: String
        let declaredDirectly: Bool?
    }

    /// A detail field read leniently: a value of an unexpected type becomes `nil` instead of
    /// failing the whole list. Only for fields the list can do without (the details').
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Value.self)
        }
    }

    /// A cask's `depends_on`: only the formulae matter here (`macos`, `arch`… are ignored).
    private struct DependsOnDTO: Decodable {
        let formula: [String]?
    }

    /// One entry of a cask's `artifacts`. Only apps matter here; the other kinds
    /// (binaries, uninstall steps…) have other shapes and are ignored, never an error.
    private struct ArtifactDTO: Decodable {
        let appPaths: [String]

        private enum CodingKeys: String, CodingKey { case app, target }

        /// A list entry that may be a name or an object: keeps the names only.
        private struct Name: Decodable {
            let value: String?
            init(from decoder: any Decoder) throws {
                value = try? decoder.singleValueContainer().decode(String.self)
            }
        }

        init(from decoder: any Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self),
                let apps = try? container.decode([Name].self, forKey: .app)
            else {
                appPaths = []
                return
            }
            let names = apps.compactMap(\.value)
            // brew states where a single app goes; otherwise apps land in /Applications.
            if names.count == 1, let target = try? container.decode(String.self, forKey: .target) {
                appPaths = [target]
            } else {
                appPaths = names.map { "/Applications/\($0)" }
            }
        }
    }

    /// One entry of `brew services info --json` (`services/formula_wrapper.rb`, `to_hash`).
    /// Only `name` and `status` are required: the others may be missing for a service whose
    /// formula gives no command.
    private struct ServiceDTO: Decodable {
        let name: String
        let status: String
        let loaded: Lenient<Bool>?
        let registered: Lenient<Bool>?
        let pid: Lenient<Int>?
        let exitCode: Lenient<Int>?
        let user: Lenient<String>?
        let logPath: Lenient<String>?
        let errorLogPath: Lenient<String>?
        let interval: Lenient<Int>?
        let cron: Lenient<String>?

        var service: BrewService {
            BrewService(
                name: name,
                status: shownStatus,
                isLoaded: loaded?.value ?? false,
                isRegistered: registered?.value ?? false,
                logPath: nonEmpty(logPath?.value),
                errorLogPath: nonEmpty(errorLogPath?.value),
                schedule: interval?.value.map { .interval(seconds: $0) } ?? nonEmpty(cron?.value).map { .cron($0) }
            )
        }

        private var shownStatus: BrewService.Status {
            // A service started with sudo belongs to root (`owner`): its state is read in the
            // user's launchd domains only, without sudo.
            if user?.value == "root" { return .administrator }
            switch status {
            case "started": return .running(pid: pid?.value ?? 0)
            case "none", "stopped": return .stopped
            case "error": return .error(exitCode: exitCode?.value ?? 0)
            case "scheduled": return .scheduled
            default: return .unknown
            }
        }
    }

    /// Formulae and casks have the same fields here.
    private struct OutdatedDTO: Decodable {
        struct Package: Decodable {
            let name: String
            let currentVersion: String
            let pinned: Bool?

            func outdatedPackage(kind: BrewPackageKind) -> BrewOutdatedPackage {
                BrewOutdatedPackage(kind: kind, name: name, currentVersion: currentVersion, isPinned: pinned ?? false)
            }
        }
        let formulae: [Package]
        let casks: [Package]
    }
}
