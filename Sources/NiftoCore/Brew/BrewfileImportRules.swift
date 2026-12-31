// SPDX-License-Identifier: GPL-3.0-or-later

/// A source (without `package`) or a package of the file, whatever the number of its lines and names.
struct BrewfileImportItem {
    let name: String
    let package: BrewPackageRef?
    let line: Int
    var pin: Bool
    var options: [String]
    /// Set when Nifto cannot tell which source or package brew takes from this line.
    let refusal: BrewfileImportPlan.Reason?
    let untrustedSource: String?

    static func merged(_ entries: [BrewfileEntry], names: BrewfileImportNames) -> [Self] {
        struct Key: Hashable {
            let name: String
            let package: BrewPackageRef?
            let untrustedSource: String?
        }
        var items: [Self] = []
        var positions: [Key: Int] = [:]
        for entry in entries {
            let item = Self(entry, names: names)
            let key = Key(name: item.name, package: item.package, untrustedSource: item.untrustedSource)
            if item.refusal == nil, let position = positions[key] {
                items[position].pin = items[position].pin || item.pin
                items[position].options += item.options
            } else {
                if item.refusal == nil { positions[key] = items.count }
                items.append(item)
            }
        }
        return items
    }

    private init(_ entry: BrewfileEntry, names: BrewfileImportNames) {
        let writtenPackage = entry.packageKind.map { BrewPackageRef(name: entry.name, kind: $0) }
        package = writtenPackage.flatMap(names.realName(ofFileName:))
        untrustedSource = writtenPackage.flatMap(names.untrustedSource(ofFileName:))
        let readName = writtenPackage == nil ? BrewfileImportNames.source(inFile: entry.name) : package?.name
        name = readName ?? entry.name
        line = entry.line
        pin = entry.pin
        options = entry.optionsLeftOut + (writtenPackage == nil && entry.pin ? ["pin"] : [])
        if entry.kind == .formula, entry.optionsLeftOut.contains("full_name") {
            // brew installs the name in this option, not the line's (`bundle/installer.rb:79`, Homebrew 7.0.22).
            refusal = .rubyCode
        } else {
            refusal = readName == nil ? .invalidName : nil
        }
    }
}

struct BrewfileImportNames {
    private let facts: [BrewPackageRef: BrewInstallFacts]
    private let factsByRealName: [BrewPackageRef: BrewInstallFacts]
    private let refused: [BrewPackageRef: BrewTrustTarget]

    init(facts: [BrewPackageRef: BrewInstallFacts], refused: [BrewPackageRef: BrewTrustTarget]) {
        self.facts = Dictionary(
            facts.map { (Self.question(inFile: $0), $1) }, uniquingKeysWith: { first, _ in first })
        self.refused = Dictionary(
            refused.map { (Self.question(inFile: $0), $1) }, uniquingKeysWith: { first, _ in first })
        self.factsByRealName = Dictionary(
            facts.map { (Self.package(fromBrew: BrewPackageRef(name: $1.fullName, kind: $0.kind)), $1) },
            uniquingKeysWith: { first, _ in first })
    }

    func realName(ofFileName package: BrewPackageRef) -> BrewPackageRef? {
        guard let name = Self.package(inFile: package) else { return nil }
        return realName(name, askedAs: Self.question(inFile: package))
    }

    private func realName(_ package: BrewPackageRef, askedAs question: BrewPackageRef) -> BrewPackageRef {
        guard let facts = facts[question] else { return package }
        let realName = Self.package(fromBrew: BrewPackageRef(name: facts.fullName, kind: package.kind))
        // A source written in the file stays, or the rules about it would read another one.
        guard BrewTapName.tap(ofPackage: question.name) != nil else { return realName }
        return BrewTapName.tap(ofPackage: realName.name) == BrewTapName.tap(ofPackage: package.name)
            ? realName : package
    }

    func untrustedSource(ofFileName package: BrewPackageRef) -> String? {
        refused[Self.question(inFile: package)]?.tapName
    }

    /// `package` has its real name.
    func facts(of package: BrewPackageRef) -> BrewInstallFacts? {
        factsByRealName[package] ?? facts[package]
    }

    func conflicts(of package: BrewPackageRef) -> [BrewPackageRef] {
        guard package.kind == .formula, let facts = facts(of: package) else { return [] }
        return facts.conflictsWith.map {
            let conflict = Self.package(fromBrew: BrewPackageRef(name: $0, kind: .formula))
            let official = BrewPackageRef(name: "homebrew/core/\(conflict.name)", kind: .formula)
            let question = self.facts[official] == nil ? conflict : official
            return realName(conflict, askedAs: question).withoutSource
        }
        .uniqued()
    }

    /// `nil` for a prefix in capitals or written twice, which `tap`, `brew` and `cask` lines do not all drop alike
    /// (`bundle/dsl.rb:84-133`, `tap.rb:74`, Homebrew 7.0.22), and for "linuxbrew-", refused in any case.
    static func source(inFile name: String) -> String? {
        let source = BrewTapName.canonical(name)
        let isRead = !name.contains("/linuxbrew-") && !source.contains("/homebrew-") && !source.contains("/linuxbrew-")
        return isRead ? source : nil
    }

    /// What brew is asked. For `x` it also looks in the added sources, for `homebrew/core/x` it does not, and there it
    /// refuses capitals (Homebrew 7.0.22).
    static func question(inFile package: BrewPackageRef) -> BrewPackageRef {
        guard let source = BrewTapName.tap(ofPackage: package.name)?.lowercased(), BrewTapName.isCoreTap(source) else {
            return self.package(inFile: package) ?? package
        }
        let official = BrewTapName.canonical(source) == "homebrew/cask" ? "homebrew/cask" : "homebrew/core"
        return BrewPackageRef(
            name: "\(official)/\(BrewPackageRef.shortName(package.name).lowercased())", kind: package.kind)
    }

    private static func package(inFile package: BrewPackageRef) -> BrewPackageRef? {
        guard package.name.contains("/") else { return named(package.name, source: nil, package.kind) }
        guard let source = BrewTapName.tap(ofPackage: package.name).flatMap(source(inFile:)) else { return nil }
        return named(package.name, source: source, package.kind)
    }

    /// brew already dropped the prefix: `acme/homebrew-tap` is another source than `acme/tap`.
    static func package(fromBrew package: BrewPackageRef) -> BrewPackageRef {
        named(package.name, source: BrewTapName.tap(ofPackage: package.name)?.lowercased(), package.kind)
    }

    private static func named(_ name: String, source: String?, _ kind: BrewPackageKind) -> BrewPackageRef {
        guard let source else { return BrewPackageRef(name: name.lowercased(), kind: kind) }
        let shortName = BrewPackageRef.shortName(name).lowercased()
        return BrewPackageRef(
            name: BrewTapName.isCoreTap(source) ? shortName : "\(source)/\(shortName)", kind: kind)
    }
}

struct BrewfileImportRules {
    private let installed: Set<BrewPackageRef>
    private let installedByShortName: [BrewPackageRef: BrewPackageRef]
    private let addedSources: [String: BrewTap]
    private let addresses: [String: Set<String>]
    private let isFullyRead: Bool
    private let notFound: Set<BrewPackageRef>
    private let names: BrewfileImportNames

    init(
        document: BrewfileDocument, items: [BrewfileImportItem], installed: [BrewPackageRef],
        addedSources: [BrewTap], notFound: Set<BrewPackageRef>, names: BrewfileImportNames
    ) {
        let installed = installed.map(BrewfileImportNames.package(fromBrew:))
        self.installed = Set(installed)
        installedByShortName = Dictionary(
            installed.map { ($0.withoutSource, $0) }, uniquingKeysWith: { first, _ in first })
        self.addedSources = Dictionary(addedSources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addresses = document.entries.reduce(into: [:]) { addresses, entry in
            guard let remote = entry.remote, let source = BrewfileImportNames.source(inFile: entry.name) else { return }
            addresses[source, default: []].insert(remote)
        }
        isFullyRead = items.allSatisfy { $0.refusal == nil } && document.skipped.allSatisfy(\.reason.isUnderstood)
        self.notFound = Set(notFound.compactMap(names.realName(ofFileName:)))
        self.names = names
    }

    func isInstalled(_ package: BrewPackageRef) -> Bool { installed.contains(package) }

    func installedName(_ package: BrewPackageRef) -> String? { installedByShortName[package.withoutSource]?.name }

    func isAdded(source: String) -> Bool { addedSources[source] != nil }

    func reasonToLeaveOut(source: String) -> BrewfileImportPlan.Reason? {
        if BrewTapName.isCoreTap(source) || BrewTapName.retiredOfficial.contains(source) || BrewTapName.isMoved(source)
        {
            return .noLongerNeeded
        }
        guard let added = addedSources[source] else {
            if addresses[source] != nil { return .customAddress }
            // A line that is not read may hold the address of any source.
            return isFullyRead ? nil : .fileNotFullyRead
        }
        return addresses[source, default: []].allSatisfy { $0 == added.remote } ? nil : .addedWithAnotherAddress
    }

    /// `package` is not installed under its own name.
    func reasonToLeaveOut(_ package: BrewPackageRef, untrustedSource: String?) -> BrewfileImportPlan.Reason? {
        let source = BrewTapName.tap(ofPackage: package.name)
        // A name given by brew, which it would read differently in the file Nifto writes.
        if let source, BrewfileImportNames.source(inFile: source) != source { return .invalidName }
        let sourceReason = source.flatMap { reasonToLeaveOut(source: $0) }
        if sourceReason == .noLongerNeeded { return sourceReason }
        if let other = installedName(package) {
            return .installedFrom(BrewTapName.tap(ofPackage: other) ?? package.kind.officialSource)
        }
        if let sourceReason { return sourceReason }
        if let untrustedSource { return .sourceNotTrusted(untrustedSource) }
        if notFound.contains(package) { return .notFound }
        guard let facts = names.facts(of: package) else { return nil }
        if facts.isDisabled { return .disabled }
        return facts.isForThisMac ? nil : .notForThisMac
    }
}

extension BrewfileSkippedLine.Reason {
    fileprivate var isUnderstood: Bool {
        switch self {
        case .rubyCode, .invalidName: false
        case .needsAnotherTool, .notForThisMac, .optionsOnly: true
        }
    }
}

extension BrewPackageRef {
    var withoutSource: Self { Self(name: Self.shortName(name), kind: kind) }

    var isFromOfficialSource: Bool { BrewTapName.tap(ofPackage: name).map(BrewTapName.isCoreTap) ?? false }
}

extension BrewPackageKind {
    fileprivate var officialSource: String {
        switch self {
        case .formula: "homebrew/core"
        case .cask: "homebrew/cask"
        }
    }
}

extension BrewfileEntry {
    fileprivate var packageKind: BrewPackageKind? {
        switch kind {
        case .tap: nil
        case .formula: .formula
        case .cask: .cask
        }
    }
}

extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
