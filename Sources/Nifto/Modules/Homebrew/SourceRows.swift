// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

struct SourceRow: Identifiable {
    enum Trust: Equatable {
        case official, trusted
        case someTrusted(Int)
        case notTrusted, notRequired
    }

    enum Kind {
        case source(BrewTap)
        case formula(String)
        case cask(String)
    }

    /// The canonical source name after "s:", the lowercased full name after "f:" or "c:":
    /// a formula and a cask may have the same name.
    let id: String
    let kind: Kind
    let name: String
    /// nil when brew has no `trust` command.
    let trust: Trust?
    let packageCount: Int
    let isInstalled: Bool
    let hidden: Int
    let commandCount: Int

    fileprivate let sources: TapsStore.Sources
    fileprivate let installedIDs: Set<SourceRow.ID>
    fileprivate let hiddenIDs: Set<SourceRow.ID>

    var children: [Self]? {
        guard case .source(let tap) = kind, !tap.isOfficial else { return nil }
        let formulae = tap.formulaNames.map { package($0, kind: .formula, of: tap) }
        let casks = tap.caskTokens.map { package($0, kind: .cask, of: tap) }
        guard !(formulae + casks).isEmpty else { return nil }
        return (formulae + casks).sorted { first, second in
            switch first.name.localizedStandardCompare(second.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            // "f:" before "c:".
            case .orderedSame: first.id > second.id
            }
        }
    }

    var help: String {
        switch kind {
        case .source(let tap):
            guard let remote = tap.remote else { return name }
            return "\(name) — \(BrewTapName.withoutCredentials(remote))"
        case .formula(let fullName), .cask(let fullName):
            return fullName
        }
    }

    private func package(_ fullName: String, kind: BrewPackageKind, of tap: BrewTap) -> Self {
        let id = SourceRows.id(ofPackage: fullName, isCask: kind == .cask)
        let isHidden = hiddenIDs.contains(id)
        return Self(
            id: id, kind: kind == .cask ? .cask(fullName) : .formula(fullName),
            name: BrewPackageRef.shortName(fullName), trust: trust(ofPackage: fullName, kind: kind, of: tap),
            packageCount: 0, isInstalled: isHidden || installedIDs.contains(id), hidden: isHidden ? 1 : 0,
            commandCount: 0, sources: sources, installedIDs: [], hiddenIDs: [])
    }

    private func trust(ofPackage fullName: String, kind: BrewPackageKind, of tap: BrewTap) -> Trust? {
        guard let list = sources.trust else { return nil }
        if !sources.requiresTrust { return .notRequired }
        // A name Nifto refuses has no entry of its own to look for: only its source can make it trusted.
        let target = BrewTrustTarget(kind: kind == .cask ? .cask : .formula, name: fullName)
        let isTrusted = target.map { list.trusts($0, in: tap) } ?? tap.isTrusted
        return isTrusted ? .trusted : .notTrusted
    }
}

enum SourceRows {

    static func rows(
        _ sources: TapsStore.Sources, installed: Set<SourceRow.ID>, hidden: Set<SourceRow.ID>
    ) -> [SourceRow] {
        sources.taps
            .sorted {
                guard $0.isOfficial == $1.isOfficial else { return $0.isOfficial }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            .map { tap in
                let packages =
                    tap.formulaNames.map { id(ofPackage: $0, isCask: false) }
                    + tap.caskTokens.map { id(ofPackage: $0, isCask: true) }
                return SourceRow(
                    id: id(ofSource: tap.name), kind: .source(tap), name: tap.name, trust: trust(of: tap, in: sources),
                    packageCount: packages.count, isInstalled: false, hidden: packages.count(where: hidden.contains),
                    commandCount: tap.commandCount, sources: sources, installedIDs: installed, hiddenIDs: hidden)
            }
    }

    static func id(ofSource name: String) -> SourceRow.ID {
        "s:" + BrewTapName.canonical(name)
    }

    static func id(ofPackage name: String, isCask: Bool) -> SourceRow.ID {
        (isCask ? "c:" : "f:") + name.lowercased()
    }

    /// Only the name decides: a "homebrew/…" source on another address counts as Homebrew's too.
    static func source(ofPackage name: String) -> String? {
        guard let source = BrewTapName.tap(ofPackage: name), !source.lowercased().hasPrefix("homebrew/") else {
            return nil
        }
        return source
    }

    /// Under the name brew refuses: `brew list` may still give a former one.
    static func hiddenNames(_ hidden: [BrewHiddenPackage]) -> Set<SourceRow.ID> {
        Set(hidden.map { id(ofPackage: $0.trustTarget?.name ?? $0.ref.name, isCask: $0.ref.kind == .cask) })
    }

    /// A package of a closed source does not count: the table no longer shows it, but keeps it in its selection.
    static func selected(
        _ selection: Set<SourceRow.ID>, in rows: [SourceRow], expanded: Set<SourceRow.ID>
    ) -> SourceRow? {
        let shown = rows.flatMap { [$0] + (expanded.contains($0.id) ? $0.children ?? [] : []) }
        let selected = shown.filter { selection.contains($0.id) }
        return selected.count == 1 ? selected.first : nil
    }

    /// Homebrew's own have a short name, which names no source.
    static func packages(in tap: BrewTap, from installed: [BrewPackage]) -> [BrewPackage] {
        installed.filter { isPackage($0.name, of: tap) }
    }

    static func isPackage(_ name: String, of tap: BrewTap) -> Bool {
        BrewTapName.tap(ofPackage: name).map(BrewTapName.canonical) == tap.id
    }

    private static func trust(of tap: BrewTap, in sources: TapsStore.Sources) -> SourceRow.Trust? {
        switch sources.trust(of: tap) {
        case .official: .official
        case .whole: .trusted
        case .some(let count): .someTrusted(count)
        case .none: .notTrusted
        case .notRequired: .notRequired
        case .notAvailable: nil
        }
    }

    // MARK: Notes

    enum Note: Hashable {
        case notRequired, notAvailable, twoLists, onlyOfficial
    }

    static func notes(_ sources: TapsStore.Sources) -> [Note] {
        var notes: [Note] = []
        if sources.trust == nil {
            notes.append(.notAvailable)
        } else if !sources.requiresTrust {
            notes.append(.notRequired)
        }
        if sources.hasTwoTrustLists { notes.append(.twoLists) }
        if sources.taps.allSatisfy(\.isOfficial) { notes.append(.onlyOfficial) }
        return notes
    }
}
