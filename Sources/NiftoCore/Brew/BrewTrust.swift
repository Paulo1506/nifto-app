// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What to trust (or stop trusting): a whole source, or one package of it.
public struct BrewTrustTarget: Sendable, Equatable {

    public enum Kind: Sendable {
        case tap, formula, cask
    }

    public let kind: Kind
    /// "user/repo" for a tap, "user/repo/name" for a package; as given (brew's own spelling).
    public let name: String
    /// "user/repo", as given.
    public let tapName: String

    /// nil when the name does not fit the kind (tap: `BrewTapName.isValid`; package: valid 3-part name).
    public init?(kind: Kind, name: String) {
        switch kind {
        case .tap:
            guard BrewTapName.isValid(name) else { return nil }
            tapName = name
        case .formula, .cask:
            guard let tap = BrewTapName.tap(ofPackage: name) else { return nil }
            tapName = tap
        }
        self.kind = kind
        self.name = name
    }

    /// The last part of a package name; the tap name for a tap.
    public var shortName: String {
        kind == .tap ? name : BrewPackageRef.shortName(name)
    }

    /// The option that tells `brew trust` and `brew untrust` what the name is.
    public var flag: String {
        switch kind {
        case .tap: "--tap"
        case .formula: "--formula"
        case .cask: "--cask"
        }
    }
}

extension BrewTrustTarget {

    /// The package brew's refusal names, from the first line of its reason:
    /// "Refusing to load formula user/repo/name from untrusted tap user/repo." (`trust.rb:540`, Homebrew 7.0.21).
    ///
    /// nil for any other sentence, for a `brew` command (refused with the same words), for an invalid name and for a
    /// tap that is not the package's: better no target than a wrong one.
    public init?(refusal reason: String) {
        let firstLine = reason.split(whereSeparator: \.isNewline).first ?? ""
        let line = firstLine.trimmingCharacters(in: .whitespaces)
        guard let separator = line.range(of: " from untrusted tap ") else { return nil }

        let refused = line[..<separator.lowerBound]
        let kinds: [(prefix: String, kind: Kind)] = [
            ("Refusing to load formula ", .formula), ("Refusing to load cask ", .cask),
        ]
        guard let (prefix, kind) = kinds.first(where: { refused.hasPrefix($0.prefix) }) else { return nil }
        self.init(kind: kind, name: String(refused.dropFirst(prefix.count)))

        guard line[separator.upperBound...] == "\(tapName)." else { return nil }
    }
}

/// The packages brew's trust list names one by one (`brew trust --json=v1`), lowercased as brew stores them.
///
/// "user/repo/name", or "<address>/name" for a tap on a custom remote (`trust.rb:417-426`, Homebrew 7.0.21).
/// Whether a whole source is trusted is not here: `brew tap-info` says it (`trusted`).
public struct BrewTrustList: Sendable, Equatable {
    public let formulae: Set<String>
    public let casks: Set<String>

    public init(formulae: Set<String>, casks: Set<String>) {
        self.formulae = Set(formulae.map { $0.lowercased() })
        self.casks = Set(casks.map { $0.lowercased() })
    }
}

extension BrewParser {

    /// `brew trust --json=v1`. Missing or null keys are empty sets; the other keys ("taps", "commands") are ignored.
    public static func trustList(from data: Data) throws -> BrewTrustList {
        let dto: TrustListDTO
        do {
            dto = try JSONDecoder().decode(TrustListDTO.self, from: data)
        } catch {
            throw ParseError.invalidJSON(details: "not valid JSON")
        }
        return BrewTrustList(formulae: Set(dto.formulae ?? []), casks: Set(dto.casks ?? []))
    }

    private struct TrustListDTO: Decodable {
        let formulae: [String]?
        let casks: [String]?
    }
}
