// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct BrewTrustTarget: Sendable, Equatable {

    public enum Kind: Sendable {
        case tap, formula, cask
    }

    public let kind: Kind
    public let name: String
    public let tapName: String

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

    public var shortName: String {
        kind == .tap ? name : BrewPackageRef.shortName(name)
    }

    public var flag: String {
        switch kind {
        case .tap: "--tap"
        case .formula: "--formula"
        case .cask: "--cask"
        }
    }
}

extension BrewTrustTarget {

    /// Reads "Refusing to load formula user/repo/name from untrusted tap user/repo." (`trust.rb:540`, Homebrew 7.0.21).
    /// `nil` for any other sentence: better no target than a wrong one.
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

public struct BrewTrustList: Sendable, Equatable {
    public let formulae: Set<String>
    public let casks: Set<String>

    public init(formulae: Set<String>, casks: Set<String>) {
        self.formulae = Set(formulae.map { $0.lowercased() })
        self.casks = Set(casks.map { $0.lowercased() })
    }
}

extension BrewParser {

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
