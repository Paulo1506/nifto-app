// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("BrewfileImportPlan")
struct BrewfileImportPlanTests {
    typealias Plan = BrewfileImportPlan

    // MARK: Installed packages

    @Test func onlyMissingPackagesAreInstalled() {
        let plan = plan([brew("jq"), brew("wget")], installed: ["jq"], facts: ["wget": .init(fullName: "wget")])
        #expect(plan.formulae == [Plan.Package(name: "wget", notes: [])])
        #expect(plan.alreadyInstalled.map(\.name) == ["jq"])
        #expect(plan.packageCount == 1)
        #expect(plan.leftOut.isEmpty)
    }

    @Test func aNameInCapitalsIsTheSamePackage() {
        let plan = plan([brew("JQ")], installed: ["jq"])
        #expect(plan.alreadyInstalled.map(\.name) == ["jq"])
        #expect(plan.packageCount == 0)
        #expect(
            self.plan([brew("Acme/Tap/X")], installed: ["acme/tap/x"]).alreadyInstalled.map(\.name) == ["acme/tap/x"])
    }

    @Test func anInstalledPackageDoesNotNeedItsSource() {
        let plan = plan([brew("getsentry/tools/sentry-cli")], installed: ["getsentry/tools/sentry-cli"])
        #expect(plan.alreadyInstalled.map(\.name) == ["getsentry/tools/sentry-cli"])
        #expect(plan.leftOut.isEmpty)
        #expect(plan.sources.isEmpty)
    }

    @Test func aPackageInstalledFromAnotherSourceIsLeftOut() {
        #expect(
            plan([brew("foo")], installed: ["acme/tap/foo"]).leftOut == [
                left(1, "foo", .installedFrom("acme/tap"))
            ])
        #expect(
            plan([brew("acme/tap/foo")], installed: ["foo"]).leftOut == [
                left(1, "acme/tap/foo", .installedFrom("homebrew/core"))
            ])
        #expect(
            plan([cask("acme/tap/foo")], installedCasks: ["foo"]).leftOut == [
                left(1, "acme/tap/foo", .installedFrom("homebrew/cask"))
            ])
    }

    @Test func aFormulaAndACaskAreTwoPackages() {
        let plan = plan([brew("docker"), cask("docker")], installed: ["docker"])
        #expect(plan.alreadyInstalled.map(\.name) == ["docker"])
        #expect(plan.casks.map(\.name) == ["docker"])

        let missing = self.plan([brew("foo"), cask("acme/tap/foo")], selected: ["acme/tap"])
        #expect(missing.formulae.map(\.name) == ["foo"])
        #expect(missing.casks.map(\.name) == ["acme/tap/foo"])
    }

    @Test func whatIsInstalledHasItsKind() {
        let plan = plan(
            [brew("docker"), cask("docker"), tap("acme/tap")], installed: ["docker"], installedCasks: ["docker"],
            added: [added("acme/tap")])
        #expect(
            plan.alreadyInstalled == [
                Plan.Installed(name: "docker", kind: .formula), Plan.Installed(name: "docker", kind: .cask),
                Plan.Installed(name: "acme/tap", kind: .tap),
            ])
    }

    // MARK: Notes

    @Test func aCaskTakesOverAnAppAlreadyThere() {
        let facts = ["firefox": BrewInstallFacts(fullName: "firefox", appNames: ["Firefox.app", "Other.app"])]
        let present = plan([cask("firefox")], caskFacts: facts, apps: ["Firefox.app"])
        #expect(present.casks == [Plan.Package(name: "firefox", notes: [.takesOver(["Firefox.app"])])])
        #expect(plan([cask("firefox")], caskFacts: facts).casks.first?.notes == [])
    }

    @Test func aPasswordMayBeAsked() {
        let plan = plan([cask("x")], caskFacts: ["x": .init(fullName: "x", mayAskForPassword: true)])
        #expect(plan.casks == [Plan.Package(name: "x", notes: [.mayAskForPassword])])
    }

    @Test func aFormulaUnlinksTheInstalledOneItConflictsWith() {
        let facts = ["x": BrewInstallFacts(fullName: "x", conflictsWith: ["jq"])]
        #expect(plan([brew("x")], installed: ["jq"], facts: facts).formulae.first?.notes == [.unlinks(["jq"])])
        #expect(plan([brew("x")], facts: facts).formulae.first?.notes == [])
        #expect(
            plan([cask("x")], installed: ["jq"], installedCasks: ["jq"], caskFacts: facts).casks.first?.notes == [])
    }

    @Test(arguments: [["moreutils", "parallel"], ["parallel", "moreutils"]])
    func theLaterOfTwoConflictingFormulaeUnlinksTheOther(_ names: [String]) {
        let plan = plan(
            names.map { brew($0) },
            facts: [
                "moreutils": .init(fullName: "moreutils", conflictsWith: ["parallel"]),
                "parallel": .init(fullName: "parallel", conflictsWith: ["moreutils"]),
            ])
        #expect(
            plan.formulae == [
                Plan.Package(name: names[0], notes: []), Plan.Package(name: names[1], notes: [.unlinks([names[0]])]),
            ])
    }

    @Test func theOnlyFormulaThatDeclaresAConflictUnlinksTheOther() {
        let plan = plan(
            [brew("moreutils"), brew("parallel")],
            facts: [
                "moreutils": .init(fullName: "moreutils", conflictsWith: ["parallel"]),
                "parallel": .init(fullName: "parallel"),
            ])
        #expect(plan.formulae.map(\.notes) == [[.unlinks(["parallel"])], []])
    }

    @Test func aFormulaLeftOutIsNotUnlinked() {
        let plan = plan(
            [brew("moreutils"), brew("parallel")],
            facts: [
                "moreutils": .init(fullName: "moreutils", isDisabled: true, conflictsWith: ["parallel"]),
                "parallel": .init(fullName: "parallel", conflictsWith: ["moreutils"]),
            ])
        #expect(plan.formulae == [Plan.Package(name: "parallel", notes: [])])
    }

    @Test func aConflictDoesNotNameTheSource() {
        let facts = ["x": BrewInstallFacts(fullName: "x", conflictsWith: ["jq"])]
        #expect(
            plan([brew("x")], installed: ["acme/tap/jq"], facts: facts).formulae.first?.notes == [
                .unlinks(["acme/tap/jq"])
            ])
        let missing = plan([brew("x"), brew("acme/tap/jq")], facts: facts, selected: ["acme/tap"])
        #expect(missing.formulae.first?.notes == [.unlinks(["acme/tap/jq"])])

        let withSource = ["x": BrewInstallFacts(fullName: "x", conflictsWith: ["acme/tap/jq"])]
        #expect(plan([brew("x")], installed: ["jq"], facts: withSource).formulae.first?.notes == [.unlinks(["jq"])])
        #expect(plan([brew("x"), brew("jq")], facts: withSource).formulae.first?.notes == [.unlinks(["jq"])])
    }

    @Test func aFormulaThatConflictsWithItsOfficialNamesakeDoesNotUnlinkItself() {
        let plan = plan(
            [brew("acme/tap/jq")], facts: ["acme/tap/jq": .init(fullName: "acme/tap/jq", conflictsWith: ["jq"])],
            selected: ["acme/tap"])
        #expect(plan.formulae.first?.notes == [.from("acme/tap")])
    }

    @Test func aConflictUnderAnotherNameIsTheSameFormula() {
        let postgres = BrewInstallFacts(fullName: "postgresql@19")
        let plan = plan(
            [brew("postgres"), brew("x")],
            facts: [
                "postgres": postgres,
                "x": .init(fullName: "x", conflictsWith: ["postgres", "postgresql@19"]),
            ])
        #expect(plan.formulae.map(\.notes) == [[], [.unlinks(["postgresql@19"])]])
    }

    @Test(arguments: ["postgres", "homebrew/core/postgres"])
    func aConflictUnderAFormerNameIsFoundHoweverTheFileWritesIt(_ name: String) {
        let plan = plan(
            [brew(name), brew("x")],
            facts: [
                name: .init(fullName: "postgresql@19"), "x": .init(fullName: "x", conflictsWith: ["postgres"]),
            ])
        #expect(plan.formulae.map(\.notes) == [[], [.unlinks(["postgresql@19"])]])
    }

    // MARK: What brew says

    @Test func whatBrewSaysHoldsUnderAnotherName() {
        let plan = plan([cask("old-x")], caskFacts: ["old-x": .init(fullName: "x", mayAskForPassword: true)])
        #expect(plan.casks == [Plan.Package(name: "x", notes: [.mayAskForPassword])])
    }

    @Test func aPackageBrewCannotInstallIsLeftOut() {
        let plan = plan(
            [brew("old"), brew("linux"), brew("nosuchname"), brew("nofact")],
            facts: [
                "old": .init(fullName: "old", isDisabled: true),
                "linux": .init(fullName: "linux", isForThisMac: false),
            ], notFound: ["nosuchname"])
        #expect(
            plan.leftOut == [
                left(1, "old", .disabled), left(2, "linux", .notForThisMac), left(3, "nosuchname", .notFound),
            ])
        #expect(plan.formulae == [Plan.Package(name: "nofact", notes: [])])
    }

    @Test(arguments: [
        (BrewfileSkippedLine.Reason.rubyCode, Plan.Reason.rubyCode),
        (.needsAnotherTool("mas"), .needsAnotherTool("mas")),
        (.notForThisMac, .notForThisMac),
        (.invalidName, .invalidName),
        (.optionsOnly, .optionsOnly),
    ])
    func aSkippedLineIsLeftOutAsReadInTheFile(_ reason: BrewfileSkippedLine.Reason, _ expected: Plan.Reason) {
        let document = BrewfileDocument(
            entries: [
                BrewfileEntry(kind: .formula, name: "wget", line: 4, remote: nil, pin: false, optionsLeftOut: [])
            ],
            skipped: [BrewfileSkippedLine(line: 3, text: "puts", reason: reason)])
        let plan = Plan(
            document: document, installed: [], addedSources: [], facts: [:], notFound: [], refused: [:],
            appExists: { _ in false })
        #expect(plan.leftOut == [Plan.LeftOut(line: 3, subject: .statement("puts"), reason: expected)])
        #expect(plan.formulae.map(\.name) == ["wget"])
    }

    // MARK: Options

    @Test func onlyAPackageThisImportInstallsIsPinned() {
        let missing = plan([brew("wget", pin: true, options: ["link"]), brew("yq")])
        #expect(missing.packagesToPin == [BrewPackageRef(name: "wget", kind: .formula)])
        #expect(missing.formulae.map(\.notes) == [[.pinnedAfterInstall], []])
        #expect(missing.optionsLeftOut == [Plan.OptionLeftOut(option: "link", names: ["wget"])])

        let installed = plan([brew("jq", pin: true)], installed: ["jq"])
        #expect(installed.packagesToPin.isEmpty)
        #expect(installed.optionsLeftOut == [Plan.OptionLeftOut(option: "pin", names: ["jq"])])

        #expect(plan([brew("acme/tap/x", pin: true)]).packagesToPin.isEmpty)
    }

    @Test(arguments: ["acme/tap", "homebrew/cask-fonts", "Acme/Homebrew-Tap"])
    func aPinOnASourceIsListed(_ name: String) {
        let plan = plan([tap(name, pin: true, options: ["trusted"])])
        #expect(
            plan.optionsLeftOut == [
                Plan.OptionLeftOut(option: "trusted", names: [name]), Plan.OptionLeftOut(option: "pin", names: [name]),
            ])
    }

    @Test func anOptionIsListedOnceWithItsNames() {
        let plan = plan([
            tap("acme/tap", options: ["trusted"]), cask("firefox", options: ["args"]),
            cask("zoom", options: ["args"]), cask("zoom", options: ["args", "greedy"]),
        ])
        #expect(
            plan.optionsLeftOut == [
                Plan.OptionLeftOut(option: "trusted", names: ["acme/tap"]),
                Plan.OptionLeftOut(option: "args", names: ["firefox", "zoom"]),
                Plan.OptionLeftOut(option: "greedy", names: ["zoom"]),
            ])
    }

    // MARK: One package, several names

    @Test func aPackageWrittenTwiceIsOnePackage() {
        let twice = plan([brew("jq"), brew("jq", pin: true)])
        #expect(twice.formulae == [Plan.Package(name: "jq", notes: [.pinnedAfterInstall])])

        let postgres = BrewInstallFacts(fullName: "postgresql@19")
        let facts = ["postgres": postgres, "postgresql": postgres]
        let entries = [brew("postgres"), brew("postgresql")]
        #expect(plan(entries, facts: facts).formulae.map(\.name) == ["postgresql@19"])
        #expect(
            plan(entries, installed: ["postgresql@19"], facts: facts).alreadyInstalled.map(\.name) == ["postgresql@19"])
    }

    @Test(arguments: [[], ["acme/tap"]] as [Set<String>])
    func theFirstOfTwoPackagesWithTheSameNameIsInstalled(_ selected: Set<String>) {
        let plan = plan([brew("foo"), brew("acme/tap/foo")], selected: selected)
        #expect(plan.formulae.map(\.name) == ["foo"])
        #expect(plan.leftOut == [left(2, "acme/tap/foo", .sameName)])
    }

    @Test func aPackageOfASourceNotSelectedDoesNotTakeTheName() {
        var plan = plan([brew("acme/tap/foo"), brew("foo")])
        #expect(plan.formulae.map(\.name) == ["foo"])
        #expect(plan.leftOut == [left(1, "acme/tap/foo", .sourceNotIncluded)])

        plan.selectedSources = ["acme/tap"]
        #expect(plan.formulae.map(\.name) == ["acme/tap/foo"])
        #expect(plan.leftOut == [left(2, "foo", .sameName)])
    }

    @Test func checkingASourceMovesItsPackages() {
        let plan = plan([brew("jq"), brew("acme/tap/x"), cask("acme/tap/y")])
        #expect(plan.formulae.map(\.name) == ["jq"])
        #expect(plan.leftOut.map(\.reason) == [.sourceNotIncluded, .sourceNotIncluded])

        var copy = plan
        copy.selectedSources = ["acme/tap"]
        #expect(copy.formulae.map(\.name) == ["jq", "acme/tap/x"])
        #expect(copy.casks.map(\.name) == ["acme/tap/y"])
        #expect(copy.leftOut.isEmpty)
        #expect(plan.packageCount == 1)
    }

    @Test func onlyTheSourcesToAddAreCounted() {
        let lines = [tap("acme/tap"), tap("acme/other"), brew("added/tap/x")]
        let sources = [added("added/tap")]
        #expect(plan(lines, added: sources).newSourceCount == 0)
        #expect(plan(lines, added: sources, selected: ["acme/tap"]).newSourceCount == 1)
        #expect(plan(lines, added: sources, selected: ["acme/tap", "acme/other"]).newSourceCount == 2)
        #expect(plan(lines, added: sources, selected: ["added/tap"]).newSourceCount == 0)
        #expect(plan(lines, added: sources, selected: ["not/offered"]).newSourceCount == 0)
    }

    // MARK: The file brew runs

    @Test func theFileHoldsNamesOnlyInOrder() throws {
        let plan = plan(
            [
                cask("firefox", options: ["args"]), brew("wget", pin: true, options: ["link"]),
                brew("acme/tap/x"), tap("acme/tap", options: ["trusted"]), brew("jq"),
            ], installed: ["jq"], selected: ["acme/tap"])
        #expect(
            try plan.brewfileText() == """
                tap "acme/tap"
                brew "wget"
                brew "acme/tap/x"
                cask "firefox"

                """)
    }

    @Test(arguments: [BrewfileEntry.Kind.formula, .cask, .tap])
    func everyNameIsCheckedAgainBeforeWriting(_ kind: BrewfileEntry.Kind) {
        let name = kind == .tap ? "-x/y" : "-x"
        let plan = plan([Line(kind: kind, name: name)], selected: [name])
        #expect(plan.leftOut.isEmpty)
        #expect {
            try plan.brewfileText()
        } throws: { error in
            guard case BrewError.invalidInput(name) = error else { return false }
            return true
        }
    }
}

// MARK: Helpers

extension BrewfileImportPlanTests {
    struct Line {
        let kind: BrewfileEntry.Kind
        let name: String
        var remote: String?
        var pin = false
        var options: [String] = []
    }

    func tap(_ name: String, remote: String? = nil, pin: Bool = false, options: [String] = []) -> Line {
        Line(kind: .tap, name: name, remote: remote, pin: pin, options: options)
    }

    func brew(_ name: String, pin: Bool = false, options: [String] = []) -> Line {
        Line(kind: .formula, name: name, pin: pin, options: options)
    }

    func cask(_ name: String, options: [String] = []) -> Line {
        Line(kind: .cask, name: name, options: options)
    }

    func added(_ name: String, remote: String? = nil) -> BrewTap {
        BrewTap(
            name: name, isOfficial: false, isTrusted: false, remote: remote, hasCustomRemote: remote != nil,
            formulaNames: [], caskTokens: [], commandCount: 0, path: "")
    }

    func left(_ line: Int, _ name: String, _ reason: Plan.Reason) -> Plan.LeftOut {
        Plan.LeftOut(line: line, subject: .name(name), reason: reason)
    }

    func plan(
        _ lines: [Line], installed: [String] = [], installedCasks: [String] = [], added: [BrewTap] = [],
        facts: [String: BrewInstallFacts] = [:], caskFacts: [String: BrewInstallFacts] = [:],
        notFound: [String] = [], refused: [String: String] = [:], apps: Set<String> = [], selected: Set<String> = [],
        skipped: BrewfileSkippedLine.Reason? = nil
    ) -> Plan {
        let entries = lines.enumerated().map { index, line in
            BrewfileEntry(
                kind: line.kind, name: line.name, line: index + 1, remote: line.remote, pin: line.pin,
                optionsLeftOut: line.options)
        }
        func refs(_ names: [String], _ kind: BrewPackageKind) -> [BrewPackageRef] {
            names.map { BrewPackageRef(name: $0, kind: kind) }
        }
        var allFacts: [BrewPackageRef: BrewInstallFacts] = [:]
        for (name, value) in facts { allFacts[BrewPackageRef(name: name, kind: .formula)] = value }
        for (name, value) in caskFacts { allFacts[BrewPackageRef(name: name, kind: .cask)] = value }
        var allRefused: [BrewPackageRef: BrewTrustTarget] = [:]
        for (name, fullName) in refused {
            allRefused[BrewPackageRef(name: name, kind: .formula)] = BrewTrustTarget(kind: .formula, name: fullName)
        }
        var plan = Plan(
            document: BrewfileDocument(
                entries: entries,
                skipped: skipped.map { [BrewfileSkippedLine(line: 0, text: "skipped", reason: $0)] } ?? []),
            installed: refs(installed, .formula) + refs(installedCasks, .cask), addedSources: added,
            facts: allFacts, notFound: Set(refs(notFound, .formula)), refused: allRefused, appExists: apps.contains)
        plan.selectedSources = selected
        return plan
    }
}
