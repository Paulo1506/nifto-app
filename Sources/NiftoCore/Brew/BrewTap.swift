// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct BrewTap: Sendable, Hashable {
    public let name: String
    public let isOfficial: Bool
    /// The whole source: packages trusted one by one do not count.
    public let isTrusted: Bool
    /// May hold credentials: hide them before showing it.
    public let remote: String?
    public let hasCustomRemote: Bool
    public let formulaNames: [String]
    public let caskTokens: [String]
    public let commandCount: Int
    public let path: String

    public init(
        name: String, isOfficial: Bool, isTrusted: Bool, remote: String?, hasCustomRemote: Bool,
        formulaNames: [String], caskTokens: [String], commandCount: Int, path: String
    ) {
        self.name = name
        self.isOfficial = isOfficial
        self.isTrusted = isTrusted
        self.remote = remote
        self.hasCustomRemote = hasCustomRemote
        self.formulaNames = formulaNames
        self.caskTokens = caskTokens
        self.commandCount = commandCount
        self.path = path
    }

    public var id: String { name.lowercased() }
}

public enum BrewTapTrust: Sendable, Equatable {
    case official
    case whole
    case some(Int)
    case none
    case notRequired
    case notAvailable

    public static func of(_ tap: BrewTap, list: BrewTrustList?, trustRequired: Bool) -> Self {
        guard let list else { return .notAvailable }
        guard trustRequired else { return .notRequired }
        if tap.isOfficial { return .official }
        if tap.isTrusted { return .whole }
        let count = list.packageEntryCount(of: tap)
        return count > 0 ? .some(count) : .none
    }
}

extension BrewTrustList {

    /// A package may be listed under both the source's name and its address: it counts once.
    public func packageEntryCount(of tap: BrewTap) -> Int {
        let names = [formulae, casks].map { entries in
            Set(entries.compactMap { entry in Self.packageName(ofEntry: entry, in: tap) })
        }
        return names.reduce(0) { $0 + $1.count }
    }

    public func hasOwnEntry(_ target: BrewTrustTarget, in tap: BrewTap) -> Bool {
        guard target.tapName.lowercased() == tap.id else { return false }
        let entries: Set<String>
        switch target.kind {
        case .tap: return false
        case .formula: entries = formulae
        case .cask: entries = casks
        }
        let name = target.shortName.lowercased()
        return entries.contains { Self.packageName(ofEntry: $0, in: tap) == name }
    }

    public func trusts(_ target: BrewTrustTarget, in tap: BrewTap) -> Bool {
        tap.isTrusted || hasOwnEntry(target, in: tap)
    }

    /// The two forms brew looks for: "user/repo/name", and "<address>/name" on a custom remote (`trust.rb:529-535`,
    /// Homebrew 7.0.21). brew also accepts another spelling of the address, missed here on purpose: its address rules
    /// are not copied.
    private static func packageName(ofEntry entry: String, in tap: BrewTap) -> String? {
        var prefixes = ["\(tap.id)/"]
        if tap.hasCustomRemote, let remote = tap.remote { prefixes.append("\(remote.lowercased())/") }
        guard let prefix = prefixes.first(where: entry.hasPrefix) else { return nil }
        let name = entry.dropFirst(prefix.count)
        return name.isEmpty || name.contains("/") ? nil : String(name)
    }
}

extension BrewParser {

    public static func taps(from data: Data) throws -> [BrewTap] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode([TapDTO].self, from: data).compactMap(\.tap)
        } catch {
            throw ParseError.invalidJSON(details: "unexpected tap-info answer")
        }
    }

    /// `private` is left out on purpose: brew asks GitHub for it, for each third-party source on its default
    /// address (Homebrew 7.0.21).
    private struct TapDTO: Decodable {
        let name: String?
        let official: Bool?
        let trusted: Bool?
        let remote: String?
        let customRemote: Bool?
        let formulaNames: [String]?
        let caskTokens: [String]?
        let commandFiles: [String]?
        let path: String?

        var tap: BrewTap? {
            guard let name else { return nil }
            return BrewTap(
                name: name, isOfficial: isOfficial(name), isTrusted: trusted ?? false, remote: address,
                hasCustomRemote: customRemote ?? false, formulaNames: formulaNames ?? [],
                caskTokens: caskTokens ?? [], commandCount: commandFiles?.count ?? 0, path: path ?? "")
        }

        private var address: String? {
            remote.flatMap { $0.isEmpty ? nil : $0 }
        }

        /// brew's `official` only looks at the user name (`tap.rb:486-488`, Homebrew 7.0.21): anyone can take
        /// "homebrew/x" on another address. There, only homebrew/core and homebrew/cask are official, when brew trusts
        /// them.
        private func isOfficial(_ name: String) -> Bool {
            guard official == true else { return false }
            return address == nil || customRemote != true || (trusted == true && BrewTapName.isCoreTap(name))
        }
    }
}
