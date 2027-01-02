// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

extension BrewfileImportPlanTests {

    // MARK: Lines that are not read

    @Test(arguments: [BrewfileSkippedLine.Reason.rubyCode, .invalidName])
    func anUnreadLineLeavesOutTheSourcesNotAdded(_ reason: BrewfileSkippedLine.Reason) {
        let entries = [tap("acme/tap"), brew("acme/tap/x"), brew("wget")]
        let closed = plan(entries, selected: ["acme/tap"], skipped: reason)
        #expect(
            closed.leftOut.dropFirst() == [
                left(1, "acme/tap", .fileNotFullyRead), left(2, "acme/tap/x", .fileNotFullyRead),
            ])
        #expect(closed.sources.isEmpty)
        #expect(closed.formulae.map(\.name) == ["wget"])

        let added = plan(entries, added: [added("acme/tap")], selected: ["acme/tap"], skipped: reason)
        #expect(added.sources == [Plan.Source(name: "acme/tap", packageCount: 1)])
        #expect(added.formulae.map(\.name) == ["acme/tap/x", "wget"])
    }

    @Test(arguments: [BrewfileSkippedLine.Reason.needsAnotherTool("mas"), .notForThisMac, .optionsOnly])
    func aLineReadAndLeftOutKeepsTheSources(_ reason: BrewfileSkippedLine.Reason) {
        #expect(plan([brew("acme/tap/x")], skipped: reason).sources.map(\.name) == ["acme/tap"])
    }

    @Test(arguments: [
        #"tap "acme/tap", "https://#{ENV.fetch("HOMEBREW_GITHUB_API_TOKEN")}@github.com/other/homebrew-tap""#,
        #"tap("acme/tap", "https://git.example.com/t.git")"#,
        #"tap "acme/tap", "https://git.example.com/t.git" if ENV["WORK"]"#,
        #"tap "acme/tap", "https://git.example.com/t.git", :force => true"#,
        "if OS.mac?\n  tap \"acme/tap\", \"https://git.example.com/t.git\"\nend",
        #"[["acme/tap", "https://git.example.com/t.git"]].each { |name, url| tap name, url }"#,
    ])
    func anAddressHiddenInRubyCodeNeverOffersTheSource(_ line: String) async throws {
        let file = Data("\(line)\nbrew \"acme/tap/x\"\n".utf8)
        let document = try await BrewfileReader(ruby: HomebrewRuby.url.value).read(file, host: .current)
        try #require(document.entries.map(\.name) == ["acme/tap/x"])
        let plan = Plan(
            document: document, installed: [], addedSources: [], facts: [:], notFound: [], refused: [:],
            appExists: { _ in false })
        #expect(plan.sources.isEmpty)
        #expect(plan.leftOut.last?.reason == .fileNotFullyRead)
    }

    // MARK: Names with more than one reading

    @Test(arguments: [
        "Acme/Homebrew-Tap", "acme/linuxbrew-tap", "acme/homebrew-homebrew-tap", "acme/homebrew-linuxbrew-tap",
    ])
    func aSourceNameWithSeveralReadingsIsRefused(_ name: String) {
        let lines = [tap(name), brew("\(name)/x"), cask("\(name)/y")]
        for line in lines {
            let plan = plan([line, brew("other/tap/z")])
            #expect(
                plan.leftOut == [left(1, line.name, .invalidName), left(2, "other/tap/z", .fileNotFullyRead)])
            #expect(plan.sources.isEmpty)
        }
    }

    @Test func aRefusedNameIsNeverTakenForAnInstalledPackage() {
        let plan = plan([brew("Acme/Homebrew-Tap/x")], installed: ["acme/homebrew-tap/x"])
        #expect(plan.leftOut == [left(1, "Acme/Homebrew-Tap/x", .invalidName)])
        #expect(plan.alreadyInstalled.isEmpty)
    }

    @Test func aNameGivenByBrewKeepsItsPrefix() throws {
        let other = plan([brew("acme/tap/x")], added: [added("acme/homebrew-tap")], selected: ["acme/tap"])
        #expect(try other.brewfileText() == "tap \"acme/tap\"\nbrew \"acme/tap/x\"\n")
        #expect(
            plan([brew("acme/tap/x")], installed: ["acme/homebrew-tap/x"]).leftOut == [
                left(1, "acme/tap/x", .installedFrom("acme/homebrew-tap"))
            ])
    }

    @Test(arguments: ["x", "other/tap/x"])
    func brewDoesNotChangeTheSourceTheFileNames(_ fullName: String) {
        let plan = plan(
            [tap("acme/tap", remote: "https://git.example.com/t.git"), brew("acme/tap/x")],
            added: [added("acme/tap", remote: "https://git.example.com/other.git")],
            facts: ["acme/tap/x": .init(fullName: fullName)])
        #expect(
            plan.leftOut == [
                left(1, "acme/tap", .addedWithAnotherAddress), left(2, "acme/tap/x", .addedWithAnotherAddress),
            ])
        #expect(plan.sources.isEmpty)

        let retired = self.plan(
            [cask("homebrew/cask-fonts/x")], caskFacts: ["homebrew/cask-fonts/x": .init(fullName: fullName)])
        #expect(retired.leftOut == [left(1, "homebrew/cask-fonts/x", .noLongerNeeded)])
    }

    @Test func whatBrewSaysHoldsForAPackageThatKeepsItsName() {
        let plan = plan([brew("acme/tap/x")], facts: ["acme/tap/x": .init(fullName: "x", isDisabled: true)])
        #expect(plan.leftOut == [left(1, "acme/tap/x", .disabled)])
    }

    @Test func aPackageRenamedInItsSourceHasItsNewName() {
        let plan = plan(
            [brew("acme/tap/old")], installed: ["acme/tap/new"],
            facts: ["acme/tap/old": .init(fullName: "acme/tap/new")])
        #expect(plan.alreadyInstalled.map(\.name) == ["acme/tap/new"])
    }

    @Test func aRealNameThatCannotBeWrittenIsLeftOut() {
        let plan = plan([brew("foo")], facts: ["foo": .init(fullName: "acme/homebrew-tap/foo")])
        #expect(plan.leftOut == [left(1, "acme/homebrew-tap/foo", .invalidName)])
        #expect(plan.sources.isEmpty)
    }

    @Test func aFormulaWithAnotherFullNameIsNotRead() {
        let option = ["full_name"]
        let formula = plan([brew("acme/tap/x", options: option), brew("other/tap/z"), brew("jq", options: option)])
        #expect(
            formula.leftOut == [
                left(1, "acme/tap/x", .rubyCode), left(2, "other/tap/z", .fileNotFullyRead), left(3, "jq", .rubyCode),
            ])
        let cask = plan([cask("firefox", options: option)])
        #expect(cask.casks.map(\.name) == ["firefox"])
        #expect(cask.optionsLeftOut == [Plan.OptionLeftOut(option: "full_name", names: ["firefox"])])
    }
}
