// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

extension BrewfileImportPlanTests {

    // MARK: Old and official sources

    @Test(arguments: ["homebrew/bundle", "homebrew/core", "caskroom/versions", "phinze/cask"])
    func anOldSourceIsNoLongerNeeded(_ name: String) throws {
        let plan = plan([tap(name)], selected: [name])
        #expect(plan.leftOut == [left(1, name, .noLongerNeeded)])
        #expect(plan.sources.isEmpty)
        #expect(try plan.brewfileText().isEmpty)
    }

    @Test(arguments: ["caskroom/versions", "homebrew/cask-fonts"])
    func aPackageOfAnOldSourceIsNoLongerNeeded(_ source: String) {
        let plan = plan([cask("\(source)/x")], selected: [source])
        #expect(plan.leftOut == [left(1, "\(source)/x", .noLongerNeeded)])
        #expect(plan.sources.isEmpty)
    }

    @Test func anOldSourceIsTheReasonEvenWhenThePackageIsInstalledWithoutIt() {
        let plan = plan([cask("homebrew/cask-fonts/font-x")], installedCasks: ["font-x"])
        #expect(plan.leftOut == [left(1, "homebrew/cask-fonts/font-x", .noLongerNeeded)])
    }

    @Test func anOfficialSourceIsNotPartOfTheName() {
        let missing = plan([brew("homebrew/core/wget")])
        #expect(missing.formulae == [Plan.Package(name: "wget", notes: [])])
        #expect(missing.sources.isEmpty)
        #expect(plan([brew("homebrew/core/wget")], installed: ["wget"]).alreadyInstalled.map(\.name) == ["wget"])
    }

    @Test(arguments: [true, false])
    func anOfficialNameIsNotThePackageOfAnotherSource(_ officialFirst: Bool) {
        let lines = [brew("Homebrew/Core/tart"), brew("tart")]
        let plan = plan(
            officialFirst ? lines : lines.reversed(), facts: ["tart": .init(fullName: "acme/tap/tart")],
            notFound: ["Homebrew/Core/tart"], selected: ["acme/tap"])
        #expect(plan.leftOut == [left(officialFirst ? 1 : 2, "tart", .notFound)])
        #expect(plan.formulae == [Plan.Package(name: "acme/tap/tart", notes: [.from("acme/tap")])])
    }

    @Test func anOfficialNameDoesNotTakeAnotherSource() {
        let plan = plan(
            [brew("homebrew/core/x")], facts: ["homebrew/core/x": .init(fullName: "acme/tap/x")])
        #expect(plan.formulae == [Plan.Package(name: "x", notes: [])])
        #expect(plan.sources.isEmpty)
    }

    // MARK: A source Homebrew does not trust

    @Test func aRefusedPackageIsLeftOutWithItsSource() {
        let plan = plan([brew("SST"), brew("jq")], refused: ["SST": "acme/tap/sst"], selected: ["acme/tap"])
        #expect(plan.leftOut == [left(1, "sst", .sourceNotTrusted("acme/tap"))])
        #expect(plan.formulae.map(\.name) == ["jq"])
        #expect(plan.sources.isEmpty)
    }

    @Test func aRefusedPackageWrittenWithItsSourceIsStillAChoice() {
        let plan = plan(
            [brew("sst"), brew("acme/tap/sst")], refused: ["sst": "acme/tap/sst"], selected: ["acme/tap"])
        #expect(plan.leftOut == [left(1, "sst", .sourceNotTrusted("acme/tap"))])
        #expect(plan.formulae.map(\.name) == ["acme/tap/sst"])
    }

    @Test(arguments: [true, false])
    func aRefusedNameAndItsOfficialNameHaveTheirOwnReasons(_ officialFirst: Bool) {
        let lines = [brew("homebrew/core/sst"), brew("sst")]
        let plan = plan(
            officialFirst ? lines : lines.reversed(), notFound: ["homebrew/core/sst"],
            refused: ["sst": "acme/tap/sst"])
        let reasons: [Plan.Reason] = [.notFound, .sourceNotTrusted("acme/tap")]
        #expect(plan.leftOut.map(\.reason) == (officialFirst ? reasons : reasons.reversed()))
    }

    @Test func aRefusedPackageThatIsInstalledIsNotRefused() {
        let plan = plan([brew("sst")], installed: ["acme/tap/sst"], refused: ["sst": "acme/tap/sst"])
        #expect(plan.leftOut == [left(1, "sst", .installedFrom("acme/tap"))])
    }

    // MARK: Third-party sources

    @Test func aSourceIsLeftOutUntilItIsSelected() throws {
        var plan = plan([brew("acme/tap/x")])
        #expect(plan.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
        #expect(plan.leftOut == [left(1, "acme/tap/x", .sourceNotIncluded)])
        #expect(plan.packageCount == 0)
        #expect(try plan.brewfileText().isEmpty)

        plan.selectedSources = ["acme/tap"]
        #expect(plan.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
        #expect(plan.formulae == [Plan.Package(name: "acme/tap/x", notes: [.from("acme/tap")])])
        #expect(plan.leftOut.isEmpty)
        #expect(try plan.brewfileText() == "tap \"acme/tap\"\nbrew \"acme/tap/x\"\n")
    }

    @Test func aSourceAlreadyAddedIsNotAddedAgain() throws {
        let plan = plan([brew("acme/tap/x")], added: [added("Acme/tap")], selected: ["acme/tap"])
        #expect(try plan.brewfileText() == "brew \"acme/tap/x\"\n")
    }

    @Test func aSourceHasTheNameBrewGivesIt() {
        let plan = plan([tap("User/homebrew-repo"), brew("user/homebrew-repo/x")], selected: ["user/repo"])
        #expect(plan.sources == [Plan.Source(name: "user/repo", packageCount: 1)])
        #expect(plan.formulae.map(\.name) == ["user/repo/x"])
    }

    @Test func aSourceAloneCanBeAdded() throws {
        var plan = plan([tap("acme/tap")])
        #expect(plan.sources == [Plan.Source(name: "acme/tap", packageCount: 0)])
        #expect(plan.leftOut == [left(1, "acme/tap", .sourceNotIncluded)])

        plan.selectedSources = ["acme/tap"]
        #expect(plan.leftOut.isEmpty)
        #expect(try plan.brewfileText() == "tap \"acme/tap\"\n")
    }

    @Test func aSourceThatBringsNothingIsNotOffered() {
        let entries = [tap("acme/tap"), brew("acme/tap/x")]
        let withLine = plan(entries, installed: ["acme/tap/x"], added: [added("acme/tap")])
        #expect(withLine.sources.isEmpty)
        #expect(withLine.leftOut.isEmpty)
        #expect(withLine.alreadyInstalled.map(\.name) == ["acme/tap/x", "acme/tap"])

        let withoutLine = plan([brew("acme/tap/x")], installed: ["acme/tap/x"])
        #expect(withoutLine.sources.isEmpty)
        #expect(withoutLine.alreadyInstalled.map(\.name) == ["acme/tap/x"])

        let missing = plan(entries, added: [added("acme/tap")])
        #expect(missing.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
        #expect(missing.alreadyInstalled.isEmpty)
    }

    @Test func aSelectedSourceThatBringsNothingIsNotWritten() throws {
        let plan = plan([brew("foo"), brew("acme/tap/foo")], selected: ["acme/tap"])
        #expect(plan.sources.isEmpty)
        #expect(plan.alreadyInstalled.isEmpty)
        #expect(try plan.brewfileText() == "brew \"foo\"\n")
    }

    @Test func theReasonThatStaysOnceTheSourceIsSelectedWins() {
        let plan = plan([brew("acme/tap/x"), brew("acme/tap/foo")], installed: ["other/tap/foo"])
        #expect(
            plan.leftOut == [
                left(1, "acme/tap/x", .sourceNotIncluded), left(2, "acme/tap/foo", .installedFrom("other/tap")),
            ])
        #expect(plan.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
    }

    @Test func aDisabledPackageIsNotCountedInItsSource() {
        let plan = plan(
            [brew("acme/tap/old")], facts: ["acme/tap/old": .init(fullName: "acme/tap/old", isDisabled: true)])
        #expect(plan.leftOut == [left(1, "acme/tap/old", .disabled)])
        #expect(plan.sources.isEmpty)
    }

    @Test func aPackageWithAnInvalidSourceIsLeftOut() {
        let plan = plan([brew("acme/-tap/x")])
        #expect(plan.leftOut == [left(1, "acme/-tap/x", .invalidName)])
        #expect(plan.packageCount == 0)
    }

    // MARK: Addresses

    private static let address = "https://git.example.com/t.git"
    private static let otherAddress = "https://git.example.com/other.git"

    @Test func aSourceWithAnAddressMustBeAddedFirst() {
        let plan = plan(
            [tap("Acme/homebrew-tap", remote: Self.address), brew("acme/tap/x")], selected: ["acme/tap"])
        #expect(plan.leftOut == [left(1, "acme/tap", .customAddress), left(2, "acme/tap/x", .customAddress)])
        #expect(plan.sources.isEmpty)
    }

    @Test func aPackageInstalledFromElsewhereSaysSoBeforeTheAddress() {
        let plan = plan(
            [tap("acme/tap", remote: Self.address), brew("acme/tap/foo")], installed: ["other/tap/foo"])
        #expect(
            plan.leftOut == [
                left(1, "acme/tap", .customAddress), left(2, "acme/tap/foo", .installedFrom("other/tap")),
            ])
    }

    @Test func aSourceAddedAtTheSameAddressIsOffered() {
        let plan = plan(
            [tap("acme/tap", remote: Self.address), brew("acme/tap/x")],
            added: [added("acme/tap", remote: Self.address)])
        #expect(plan.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
    }

    @Test(arguments: [otherAddress, nil])
    func aSourceAddedAtAnotherAddressIsLeftOut(_ remote: String?) {
        let plan = plan(
            [tap("acme/tap", remote: Self.address), brew("acme/tap/x")],
            added: [added("acme/tap", remote: remote)], selected: ["acme/tap"])
        #expect(
            plan.leftOut == [
                left(1, "acme/tap", .addedWithAnotherAddress), left(2, "acme/tap/x", .addedWithAnotherAddress),
            ])
        #expect(plan.sources.isEmpty)
    }

    @Test(arguments: [[nil, address], [address, nil], [otherAddress, address], [address, otherAddress]])
    func oneLineWithAnotherAddressIsEnough(_ remotes: [String?]) {
        let entries = remotes.map { tap("acme/tap", remote: $0) } + [brew("acme/tap/x")]
        let plan = plan(entries, added: [added("acme/tap", remote: Self.otherAddress)])
        #expect(
            plan.leftOut == [
                left(1, "acme/tap", .addedWithAnotherAddress), left(3, "acme/tap/x", .addedWithAnotherAddress),
            ])
    }
}
