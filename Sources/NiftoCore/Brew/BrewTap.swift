// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// An installed source of packages (a tap), as `brew tap-info` describes it.
///
/// Lines of brew's code cited here (under `Library/Homebrew`) are those of Homebrew 7.0.21.
public struct BrewTap: Sendable, Hashable {
    /// "user/repo", brew's own spelling.
    public let name: String
    /// One of Homebrew's own sources. A source named "homebrew/…" on someone else's address is not, except
    /// homebrew/core and homebrew/cask when brew trusts them there, by itself or because the user said so.
    public let isOfficial: Bool
    /// brew trusts the whole source; packages trusted one by one do not count (`trust.rb:207-217`).
    public let isTrusted: Bool
    /// The git address as brew gives it, nil when there is none. It may hold credentials: hide them before showing it.
    public let remote: String?
    /// The address is not the default GitHub one. brew also says so of a source without an address (`tap.rb:996-1000`).
    public let hasCustomRemote: Bool
    /// Full names ("user/repo/name"), except those of homebrew/core, which are short.
    public let formulaNames: [String]
    /// Full names ("user/repo/name"), except those of homebrew/cask, which are short.
    public let caskTokens: [String]
    /// How many `brew` commands the source adds.
    public let commandCount: Int
    /// The source's folder.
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

    /// The name, lowercased as in the trust list.
    public var id: String { name.lowercased() }
}

/// How much of a source brew trusts.
public enum BrewTapTrust: Sendable, Equatable {
    case official
    /// The whole source.
    case whole
    /// Only this many of its packages, one by one.
    case some(Int)
    case none
    /// brew is set not to ask for trust.
    case notRequired
    /// This brew has no `trust` command.
    case notAvailable

    /// - Parameter list: nil when brew has no `trust` command.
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

    /// How many packages of this source are listed one by one. A package listed under both the source's name and
    /// its address counts once; a formula and a cask of the same name are two packages.
    public func packageEntryCount(of tap: BrewTap) -> Int {
        let names = [formulae, casks].map { entries in
            Set(entries.compactMap { entry in Self.packageName(ofEntry: entry, in: tap) })
        }
        return names.reduce(0) { $0 + $1.count }
    }

    /// Whether this package of `tap` is listed by itself. False for a whole source and for another source's package.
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

    /// Whether brew trusts `target`, a package of `tap` or `tap` itself: through the whole source or its own entry.
    public func trusts(_ target: BrewTrustTarget, in tap: BrewTap) -> Bool {
        tap.isTrusted || hasOwnEntry(target, in: tap)
    }

    /// The package an entry names, nil when it is not one of `tap`: "user/repo/name", or "<address>/name" on a custom
    /// remote, the two forms brew looks for (`trust.rb:529-535`).
    ///
    /// brew also accepts another spelling of the same address (`trust.rb:196-201`). Such an entry is missed here:
    /// brew's address rules are not copied.
    private static func packageName(ofEntry entry: String, in tap: BrewTap) -> String? {
        var prefixes = ["\(tap.id)/"]
        if tap.hasCustomRemote, let remote = tap.remote { prefixes.append("\(remote.lowercased())/") }
        guard let prefix = prefixes.first(where: entry.hasPrefix) else { return nil }
        let name = entry.dropFirst(prefix.count)
        return name.isEmpty || name.contains("/") ? nil : String(name)
    }
}

extension BrewParser {

    /// Parses `brew tap-info --json --installed`, in brew's order. An entry without a name is left out.
    public static func taps(from data: Data) throws -> [BrewTap] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode([TapDTO].self, from: data).compactMap(\.tap)
        } catch {
            throw ParseError.invalidJSON(details: "unexpected tap-info answer")
        }
    }

    /// `private` is left out on purpose: `BrewClient.taps()` keeps brew from asking GitHub for it.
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

        /// brew's `official` only looks at the user name (`tap.rb:486-488`). brew trusts such a source by itself only
        /// on its own address or without one (`tap.rb:1560-1576`), but homebrew/core and homebrew/cask on any address
        /// while it reads them from its API (`tap/abstract_core_tap.rb:34-38`): `trusted` then tells.
        /// It is also true when the user trusted that address (`trust.rb:207-210`).
        private func isOfficial(_ name: String) -> Bool {
            guard official == true else { return false }
            return address == nil || customRemote != true || (trusted == true && BrewTapName.isCoreTap(name))
        }
    }
}
