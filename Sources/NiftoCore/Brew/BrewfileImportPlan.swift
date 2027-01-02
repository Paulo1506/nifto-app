// SPDX-License-Identifier: GPL-3.0-or-later

public struct BrewfileImportPlan: Sendable {
    public struct Package: Sendable, Equatable {
        public let name: String
        public let notes: [Note]
    }

    public enum Note: Sendable, Equatable {
        case from(String)
        case takesOver([String])
        case unlinks([String])
        case mayAskForPassword
        case pinnedAfterInstall
    }

    public struct Source: Sendable, Equatable {
        public let name: String
        public let packageCount: Int
    }

    public struct Installed: Sendable, Equatable {
        public let name: String
        public let kind: BrewfileEntry.Kind
    }

    public struct LeftOut: Sendable, Equatable {
        public enum Subject: Sendable, Equatable {
            case name(String)
            case statement(String)
        }

        public let line: Int
        public let subject: Subject
        public let reason: Reason
    }

    public enum Reason: Sendable, Equatable {
        case needsAnotherTool(String)
        case rubyCode
        case notForThisMac
        case invalidName
        case optionsOnly
        case noLongerNeeded
        case customAddress
        case addedWithAnotherAddress
        case fileNotFullyRead
        case installedFrom(String)
        case notFound
        case sourceNotTrusted(String)
        case disabled
        case sameName
        case sourceNotIncluded
        case appNotConfirmed(String)
        case appAtAnotherVersion(String)
        case sourceToAddFirst
    }

    public struct OptionLeftOut: Sendable, Equatable {
        public let option: String
        public let names: [String]
    }

    public var selectedSources: Set<String> = []
    public let optionsLeftOut: [OptionLeftOut]
    public let lineCount: Int

    private let candidates: [Candidate]
    private let sourceLines: [SourceLine]
    private let installedPackages: [Installed]
    private let alwaysLeftOut: [LeftOut]

    /// `installed` holds the hidden packages too. The names in `facts`, `notFound` and `refused` are
    /// those of the file.
    public init(
        document: BrewfileDocument, installed: [BrewPackageRef], addedSources: [BrewTap],
        facts: [BrewPackageRef: BrewInstallFacts], notFound: Set<BrewPackageRef>,
        refused: [BrewPackageRef: BrewTrustTarget], appExists: (String) -> Bool
    ) {
        let names = BrewfileImportNames(facts: facts, refused: refused)
        let items = BrewfileImportItem.merged(document.entries, names: names)
        let rules = BrewfileImportRules(
            document: document, items: items, installed: installed, addedSources: addedSources, notFound: notFound,
            names: names)
        var candidates: [Candidate] = []
        var sourceLines: [SourceLine] = []
        var installedPackages: [Installed] = []
        var leftOut = document.skipped.map {
            LeftOut(line: $0.line, subject: .statement($0.text), reason: Reason($0.reason))
        }
        var options: [(option: String, name: String)] = []

        for item in items {
            options += item.options.map { ($0, item.name) }
            if let refusal = item.refusal {
                leftOut.append(LeftOut(line: item.line, subject: .name(item.name), reason: refusal))
                continue
            }
            guard let package = item.package else {
                if let reason = rules.reasonToLeaveOut(source: item.name) {
                    leftOut.append(LeftOut(line: item.line, subject: .name(item.name), reason: reason))
                } else {
                    sourceLines.append(
                        SourceLine(name: item.name, line: item.line, isAdded: rules.isAdded(source: item.name)))
                }
                continue
            }
            if rules.isInstalled(package) {
                installedPackages.append(Installed(name: item.name, kind: package.kind == .formula ? .formula : .cask))
                if item.pin { options.append(("pin", item.name)) }
            } else if let reason = rules.reasonToLeaveOut(package, untrustedSource: item.untrustedSource) {
                leftOut.append(LeftOut(line: item.line, subject: .name(item.name), reason: reason))
            } else {
                let facts = names.facts(of: package)
                let conflicts = names.conflicts(of: package)
                candidates.append(
                    Candidate(
                        package: package, line: item.line, source: BrewTapName.tap(ofPackage: package.name),
                        pin: item.pin, mayAskForPassword: facts?.mayAskForPassword ?? false,
                        presentApps: facts?.appNames.filter(appExists) ?? [], conflicts: conflicts,
                        installedConflicts: conflicts.compactMap(rules.installedName)))
            }
        }

        for candidate in candidates {
            guard let source = candidate.source, !sourceLines.contains(where: { $0.name == source }) else { continue }
            sourceLines.append(SourceLine(name: source, line: nil, isAdded: rules.isAdded(source: source)))
        }
        self.candidates = candidates
        self.sourceLines = sourceLines
        self.installedPackages = installedPackages
        self.alwaysLeftOut = leftOut
        self.optionsLeftOut = Self.grouped(options)
        self.lineCount = document.entries.count + document.skipped.count
    }

    private static func grouped(_ options: [(option: String, name: String)]) -> [OptionLeftOut] {
        let keys = options.map(\.option).uniqued()
        let names = Dictionary(grouping: options, by: \.option)
        return keys.map { OptionLeftOut(option: $0, names: (names[$0] ?? []).map(\.name).uniqued()) }
    }

    // MARK: What the selection changes

    private struct Outcome {
        var planned: [Candidate] = []
        var waitingForSource: [Candidate] = []
        var sameName: [Candidate] = []
    }

    private var outcome: Outcome {
        var outcome = Outcome()
        var takenNames: Set<BrewPackageRef> = []
        for candidate in candidates {
            if takenNames.contains(candidate.package.withoutSource) {
                outcome.sameName.append(candidate)
            } else if candidate.source.map(selectedSources.contains) ?? true {
                takenNames.insert(candidate.package.withoutSource)
                outcome.planned.append(candidate)
            } else {
                outcome.waitingForSource.append(candidate)
            }
        }
        return outcome
    }

    public var formulae: [Package] { packages(.formula) }
    public var casks: [Package] { packages(.cask) }
    public var packageCount: Int { outcome.planned.count }
    public var packagesToPin: [BrewPackageRef] { outcome.planned.filter(\.pin).map(\.package) }

    public var sources: [Source] { offeredSources.map(\.source) }

    public var newSourceCount: Int { newSources.count }

    private var newSources: [Source] {
        offeredSources.filter { !$0.line.isAdded && selectedSources.contains($0.source.name) }.map(\.source)
    }

    private var offeredSources: [(source: Source, line: SourceLine)] {
        let outcome = outcome
        let counts = Dictionary(grouping: outcome.planned + outcome.waitingForSource, by: \.source).mapValues(\.count)
        return sourceLines.compactMap { line in
            let count = counts[line.name] ?? 0
            let bringsItself = line.line != nil && !line.isAdded
            return count > 0 || bringsItself ? (Source(name: line.name, packageCount: count), line) : nil
        }
    }

    public var alreadyInstalled: [Installed] {
        let offered = Set(sources.map(\.name))
        return installedPackages
            + sourceLines.filter { $0.line != nil && !offered.contains($0.name) }
            .map { Installed(name: $0.name, kind: .tap) }
    }

    public var leftOut: [LeftOut] {
        let outcome = outcome
        let sources = offeredSources.compactMap { offered -> LeftOut? in
            guard let line = offered.line.line, !selectedSources.contains(offered.line.name) else { return nil }
            return LeftOut(line: line, subject: .name(offered.line.name), reason: .sourceNotIncluded)
        }
        let waiting = outcome.waitingForSource.map {
            LeftOut(line: $0.line, subject: .name($0.package.name), reason: .sourceNotIncluded)
        }
        let sameName = outcome.sameName.map {
            LeftOut(line: $0.line, subject: .name($0.package.name), reason: .sameName)
        }
        return (alwaysLeftOut + sources + waiting + sameName).sorted { $0.line < $1.line }
    }

    private func packages(_ kind: BrewPackageKind) -> [Package] {
        let planned = outcome.planned
        let positions = Dictionary(
            uniqueKeysWithValues: planned.enumerated().map { ($1.package.withoutSource, $0) })
        return planned.enumerated().filter { $1.package.kind == kind }.map { position, candidate in
            let missingConflicts = candidate.conflicts.compactMap { conflict -> String? in
                guard let other = positions[conflict], other != position else { return nil }
                let isDeclaredByBoth = planned[other].conflicts.contains(candidate.package.withoutSource)
                return isDeclaredByBoth && position < other ? nil : planned[other].package.name
            }
            return Package(
                name: candidate.package.name,
                notes: candidate.notes(unlinking: candidate.installedConflicts + missingConflicts))
        }
    }

    // MARK: The file brew runs

    public func brewfileText() throws -> String {
        let taps = try newSources.map { source in
            guard BrewTapName.isValid(source.name) else { throw BrewError.invalidInput(source.name) }
            return "tap \"\(source.name)\"\n"
        }
        let packages = try outcome.planned.map(\.package).byKind([.formula, .cask]).flatMap { kind, names in
            try names.map { name in
                guard BrewValidation.isValidPackageName(name) else { throw BrewError.invalidInput(name) }
                return "\(kind == .formula ? "brew" : "cask") \"\(name)\"\n"
            }
        }
        return (taps + packages).joined()
    }
}

extension BrewfileImportPlan.Reason {
    fileprivate init(_ reason: BrewfileSkippedLine.Reason) {
        switch reason {
        case .needsAnotherTool(let tool): self = .needsAnotherTool(tool)
        case .rubyCode: self = .rubyCode
        case .notForThisMac: self = .notForThisMac
        case .invalidName: self = .invalidName
        case .optionsOnly: self = .optionsOnly
        }
    }
}

private struct Candidate {
    let package: BrewPackageRef
    let line: Int
    let source: String?
    let pin: Bool
    let mayAskForPassword: Bool
    let presentApps: [String]
    let conflicts: [BrewPackageRef]
    let installedConflicts: [String]

    func notes(unlinking unlinked: [String]) -> [BrewfileImportPlan.Note] {
        var notes: [BrewfileImportPlan.Note] = []
        if let source { notes.append(.from(source)) }
        if !presentApps.isEmpty { notes.append(.takesOver(presentApps)) }
        if !unlinked.isEmpty { notes.append(.unlinks(unlinked)) }
        if mayAskForPassword { notes.append(.mayAskForPassword) }
        if pin { notes.append(.pinnedAfterInstall) }
        return notes
    }
}

private struct SourceLine {
    let name: String
    /// `nil`: only the name of a package gives this source.
    let line: Int?
    let isAdded: Bool
}
