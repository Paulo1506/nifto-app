// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Nifto
@testable import NiftoCore

@MainActor
@Suite("Brewfile import sheet", .serialized)
struct HomebrewBrewfileTests {
    typealias Plan = BrewfileImportPlan

    // MARK: Words

    @Test(
        arguments: [
            (.needsAnotherTool("mas"), "needs another tool (mas)"),
            (.rubyCode, "depends on Ruby code Nifto doesn't run"),
            (.notForThisMac, "not for this Mac"),
            (.invalidName, "not a name Homebrew uses"),
            (.optionsOnly, "an option, not a package"),
            (.customAddress, "custom address: add it from Sources"),
            (.fileNotFullyRead, "the file has lines Nifto can't read: add this source from Sources"),
            (.installedFrom("acme/tap"), "installed from acme/tap"),
            (.noLongerNeeded, "no longer needed"),
            (.notFound, "not found in Homebrew"),
            (.sourceNotTrusted("acme/tap"), "its source acme/tap is not in Homebrew's trust list"),
            (.disabled, "disabled by Homebrew"),
            (.sourceNotIncluded, "source not included"),
            (.addedWithAnotherAddress, "source added with another address"),
            (
                .appNotConfirmed("Slack.app"),
                "Nifto can't confirm that Slack.app, already on this Mac, is the same app"
            ),
            (
                .appAtAnotherVersion("Slack.app"),
                "Nifto can't confirm that Slack.app, already on this Mac, is at Homebrew's version"
            ),
            (.sourceToAddFirst, "add its source from Sources and trust it, then import again"),
            (.sameName, "same name as another package in the file"),
        ] as [(Plan.Reason, String)])
    func everyReasonHasWords(_ reason: Plan.Reason, _ words: String) {
        #expect(reason.text == words)
    }

    @Test(
        arguments: [
            (.from("acme/tap"), "From acme/tap"),
            (.takesOver(["Firefox.app"]), "Homebrew will take over Firefox.app, already on this Mac"),
            (.unlinks(["jq"]), "Unlinks jq, which conflicts with it"),
            (
                .unlinks(["jq", "yq"]),
                "Unlinks \(ListFormatter.localizedString(byJoining: ["jq", "yq"])), which conflict with it"
            ),
            (.mayAskForPassword, "May ask for your password"),
            (.pinnedAfterInstall, "Pinned after install"),
        ] as [(Plan.Note, String)])
    func everyNoteHasWords(_ note: Plan.Note, _ words: String) {
        #expect(note.text == words)
    }

    // MARK: Rows

    @Test func aFormulaAndACaskWithTheSameNameAreToldApart() throws {
        let sheet = sheet(
            plan([(.formula, "docker"), (.cask, "docker"), (.tap, "acme/tap")], installed: ["docker"], added: true))
        #expect(!sheet.texts.contains("docker"))

        try sheet.disclose("Already Installed, ·, 3")

        #expect(sheet.texts.filter { $0 == "docker" }.count == 2)
        for kind in ["Formula", "Cask", "Source"] { #expect(sheet.texts.contains(kind)) }
    }

    @Test func aLineLeftOutIsFollowedByItsNumber() {
        let skipped = [
            BrewfileSkippedLine(line: 12, text: #"mas "Xcode""#, reason: .needsAnotherTool("mas")),
            BrewfileSkippedLine(line: 1234, text: "", reason: .rubyCode),
        ]
        let texts = sheet(plan([], skipped: skipped)).texts
        for text in [#"mas "Xcode""#, "line 12", "line 1234"] { #expect(texts.contains(text)) }
        #expect(!texts.contains(""))
    }

    private static let warning =
        "Installing its packages adds them to Homebrew's trust list: Homebrew will run their code."

    @Test func aSourceWithPackagesSaysTheyWillRun() {
        let sheet = sheet(plan([(.formula, "acme/tap/x"), (.cask, "acme/tap/y")]))
        #expect(sheet.checkboxTitles == ["Include acme/tap (2 packages), \(Self.warning)"])
    }

    @Test func aSourceWithoutPackageHasNoCountNorWarning() {
        let sheet = sheet(plan([(.tap, "acme/tap")]))
        #expect(sheet.checkboxTitles == ["Include acme/tap"])
    }

    // MARK: Buttons

    @Test func installGivesThePlanAsShown() throws {
        var installed: [Plan] = []
        var cancelled = 0
        let plan = plan([(.formula, "jq"), (.formula, "acme/tap/x")])
        let sheet = sheet(plan, onCancel: { cancelled += 1 }, onInstall: { installed.append($0) })
        #expect(sheet.buttonTitles == ["Cancel", "Install 1 Package"])

        try sheet.tick("Include acme/tap (1 package), \(Self.warning)")
        #expect(sheet.buttonTitles == ["Cancel", "Install 2 Packages"])
        try sheet.press("Install 2 Packages")

        #expect(installed.map(\.selectedSources) == [["acme/tap"]])
        #expect(installed.map(\.packageCount) == [2])
        #expect(cancelled == 0)
    }

    @Test func cancelInstallsNothing() throws {
        var installed = 0
        var cancelled = 0
        let sheet = sheet(
            plan([(.formula, "jq")]), onCancel: { cancelled += 1 }, onInstall: { _ in installed += 1 })

        try sheet.press("Cancel")

        #expect(cancelled == 1)
        #expect(installed == 0)
    }

    @Test(
        arguments: [
            ([], "Install 0 Packages"),
            (["acme/one"], "Add 1 Source"),
            (["acme/one", "acme/two"], "Add 2 Sources"),
            (["not/offered"], "Install 0 Packages"),
        ] as [(Set<String>, String)])
    func theButtonSaysWhatWillRun(_ selected: Set<String>, _ title: String) throws {
        var plan = plan([(.tap, "acme/one"), (.tap, "acme/two")])
        plan.selectedSources = selected
        let sheet = sheet(plan)
        #expect(sheet.buttonTitles == ["Cancel", title])
        #expect(try sheet.isEnabled(title) == title.hasPrefix("Add"))
    }

    @Test func aSourceWithoutPackageIsAddedAlone() throws {
        var installed: [Plan] = []
        let sheet = sheet(plan([(.tap, "acme/tap")]), onInstall: { installed.append($0) })

        try sheet.tick("Include acme/tap")
        try sheet.press("Add 1 Source")

        #expect(installed.map(\.newSourceCount) == [1])
    }

    @Test func aSourceCheckedWithAPackageDoesNotChangeTheButton() {
        var plan = plan([(.formula, "jq"), (.tap, "acme/tap")])
        plan.selectedSources = ["acme/tap"]
        #expect(sheet(plan).buttonTitles == ["Cancel", "Install 1 Package"])
    }

    // MARK: Helpers

    private func sheet(
        _ plan: Plan, onCancel: @escaping () -> Void = {}, onInstall: @escaping (Plan) -> Void = { _ in }
    ) -> PressableView {
        PressableView(BrewfileImportSheet(fileName: "Brewfile", plan: plan, onCancel: onCancel, onInstall: onInstall))
    }

    /// `installed` holds for formulae and casks alike, `added` for `acme/tap`.
    private func plan(
        _ lines: [(kind: BrewfileEntry.Kind, name: String)], installed: [String] = [], added: Bool = false,
        skipped: [BrewfileSkippedLine] = []
    ) -> Plan {
        let acme = BrewTap(
            name: "acme/tap", isOfficial: false, isTrusted: false, remote: nil, hasCustomRemote: false,
            formulaNames: [], caskTokens: [], commandCount: 0, path: "")
        return Plan(
            document: BrewfileDocument(
                entries: lines.enumerated().map { index, line in
                    BrewfileEntry(
                        kind: line.kind, name: line.name, line: index + 1, remote: nil, pin: false, optionsLeftOut: [])
                }, skipped: skipped),
            installed: installed.flatMap { name in
                BrewPackageKind.allCases.map { BrewPackageRef(name: name, kind: $0) }
            },
            addedSources: added ? [acme] : [], facts: [:], notFound: [], refused: [:], appExists: { _ in false })
    }
}
