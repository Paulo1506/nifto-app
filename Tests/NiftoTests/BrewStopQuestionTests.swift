// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@testable import Nifto

@Suite("BrewStopQuestion")
struct BrewStopQuestionTests {

    @Test func aHealthCheckAPinOrASettingStopsWithoutAQuestion() {
        #expect(BrewStopQuestion(.doctor) == nil)
        #expect(BrewStopQuestion(.pin) == nil)
        #expect(BrewStopQuestion(.unpin) == nil)
        #expect(BrewStopQuestion(.setAnalytics) == nil)
        #expect(BrewStopQuestion(.service(.stop, ["colima"])) == nil)
    }

    @Test func everyChangeAsksFirst() {
        let actions: [BrewWrite.Action] = [
            .upgrade(["node"], .formula), .upgrade(["firefox"], .cask), .upgrade([], nil),
            .upgrade(["a", "b"], .formula), .install("node", .formula), .install("firefox", .cask),
            .uninstall(["node"]), .uninstall(["a", "b"]), .cleanup, .autoremove, .update,
        ]
        for action in actions {
            let question = BrewStopQuestion(action)
            #expect(question != nil, "\(action)")
            #expect(question?.title.isEmpty == false)
            #expect(question?.message.isEmpty == false)
        }
    }

    @Test func sourceCommandsAskOrNot() {
        let adding = BrewStopQuestion(.addSource("acme/x"))
        #expect(adding?.title == "Stop adding acme/x?")
        #expect(adding?.message.contains("not kept") == true)
        let removing = BrewStopQuestion(.removeSource("acme/x"))
        #expect(removing?.title == "Stop removing acme/x?")
        #expect(removing?.message.contains("partly removed") == true)
        #expect(BrewStopQuestion(.trust) == nil)
        #expect(BrewStopQuestion(.untrust) == nil)
        #expect(BrewStopQuestion(.untrustDefaultAddress) == nil)
    }

    @Test func namesTheOnePackage() {
        #expect(BrewStopQuestion(.upgrade(["node"], .formula))?.title == "Stop upgrading node?")
        #expect(BrewStopQuestion(.upgrade(["a", "b"], .formula))?.title == "Stop upgrading packages?")
        #expect(BrewStopQuestion(.uninstall(["node"]))?.title == "Stop uninstalling node?")
    }

    @Test func warnsThatAnAppMayBeMissingOnlyForCasks() {
        let formula = BrewStopQuestion(.upgrade(["node"], .formula))?.message ?? ""
        let cask = BrewStopQuestion(.upgrade(["firefox"], .cask))?.message ?? ""
        let all = BrewStopQuestion(.upgrade([], nil))?.message ?? ""
        #expect(formula.contains("current version"))
        #expect(!formula.contains("missing"))
        #expect(cask.contains("missing"))
        #expect(all.contains("missing"))
    }

    @Test func aCaskInstallWarnsThatPartOfItMayStay() {
        let formula = BrewStopQuestion(.install("wget", .formula))?.message ?? ""
        let cask = BrewStopQuestion(.install("firefox", .cask))?.message ?? ""
        #expect(cask.contains("Part of firefox"))
        #expect(!formula.contains("Part of"))
    }
}
