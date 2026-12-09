// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Turns brew command output into models. Pure functions, no process calls.
public enum BrewParser {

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

        let formulae = dto.formulae.map { formula in
            let installed = formula.installed.last
            return BrewPackage(
                kind: .formula,
                name: formula.fullName,
                displayName: formula.name,
                summary: formula.desc,
                installedVersion: installed?.version ?? "?",
                latestVersion: formula.versions?.stable,
                isOutdated: formula.outdated ?? false,
                isPinned: formula.pinned ?? false,
                installedOnRequest: installed?.installedOnRequest ?? true,
                homepage: webURL(formula.homepage)
            )
        }

        let casks = dto.casks.map { cask in
            BrewPackage(
                kind: .cask,
                name: cask.fullToken,
                displayName: cask.name?.first ?? cask.token,
                summary: cask.desc,
                installedVersion: cask.installed ?? cask.version ?? "?",
                latestVersion: cask.version,
                isOutdated: cask.outdated ?? false,
                isPinned: false,
                installedOnRequest: true,
                homepage: webURL(cask.homepage),
                appPaths: (cask.artifacts ?? []).flatMap(\.appPaths)
            )
        }

        return (formulae + casks).sorted {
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

        let formulae = dto.formulae.map {
            BrewOutdatedPackage(
                kind: .formula,
                name: $0.name,
                installedVersions: $0.installedVersions,
                currentVersion: $0.currentVersion,
                isPinned: $0.pinned ?? false
            )
        }
        let casks = dto.casks.map {
            BrewOutdatedPackage(
                kind: .cask,
                name: $0.name,
                installedVersions: $0.installedVersions,
                currentVersion: $0.currentVersion,
                isPinned: false
            )
        }
        return (formulae + casks).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: Text outputs

    /// Parses `brew search --formula|--cask <query>`: one name per line.
    public static func searchResults(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("==>") && !$0.hasPrefix("Warning:") && !$0.hasPrefix("Error:") }
    }

    /// Parses `brew cleanup --dry-run`: one "Would remove: <path> (<files>, <size>)" line per
    /// item, then "would free approximately <size> of disk space".
    public static func cleanupPreview(from text: String) -> BrewCleanupPreview {
        var items: [BrewCleanupItem] = []
        var freed: String?
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("Would remove: ") {
                items.append(cleanupItem(line.dropFirst("Would remove: ".count)))
            } else if let range = line.range(of: "would free approximately ") {
                let rest = line[range.upperBound...]
                if let end = rest.range(of: " of disk space") {
                    freed = String(rest[..<end.lowerBound])
                }
            }
        }
        return BrewCleanupPreview(items: items, freedSpace: freed)
    }

    /// "<path> (12 files, 96MB)" or "<path> (96MB)": the size is the last part in brackets.
    /// The path itself may hold spaces or brackets, so the last " (" splits them.
    private static func cleanupItem(_ text: Substring) -> BrewCleanupItem {
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards) else {
            return BrewCleanupItem(path: String(text), size: nil)
        }
        let details = text[open.upperBound..<text.index(before: text.endIndex)]
        let size = details.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return BrewCleanupItem(path: String(text[..<open.lowerBound]), size: size)
    }

    /// Parses `brew autoremove --dry-run`: the names listed after the
    /// "Would autoremove N unneeded formulae:" header.
    public static func autoremovePreview(from text: String) -> [String] {
        var names: [String] = []
        var inList = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("==>") {
                inList = line.contains("Would autoremove")
                continue
            }
            if inList, !line.isEmpty {
                names.append(line)
            }
        }
        return names
    }

    // MARK: JSON shapes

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

    private struct InfoDTO: Decodable {
        let formulae: [FormulaDTO]
        let casks: [CaskDTO]
    }

    private struct FormulaDTO: Decodable {
        struct Versions: Decodable { let stable: String? }
        struct Installed: Decodable {
            let version: String
            let installedOnRequest: Bool?
        }
        let name: String
        let fullName: String
        let desc: String?
        let homepage: String?
        let versions: Versions?
        let installed: [Installed]
        let outdated: Bool?
        let pinned: Bool?
    }

    private struct CaskDTO: Decodable {
        let token: String
        let fullToken: String
        let name: [String]?
        let desc: String?
        let homepage: String?
        let version: String?
        let installed: String?
        let outdated: Bool?
        let artifacts: [ArtifactDTO]?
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

    private struct OutdatedDTO: Decodable {
        struct Formula: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String
            let pinned: Bool?
        }
        struct Cask: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String
        }
        let formulae: [Formula]
        let casks: [Cask]
    }
}
