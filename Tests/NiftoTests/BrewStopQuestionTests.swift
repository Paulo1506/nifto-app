// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@testable import Nifto

@Suite("BrewStopQuestion")
struct BrewStopQuestionTests {

    /// A health check changes nothing; pinning and the analytics setting take a fraction of a
    /// second, and the screen shows where they stopped. They stop at once, without a question.
    @Test func aHealthCheckAPinOrASettingStopsWithoutAQuestion() {
        #expect(BrewStopQuestion(.doctor) == nil)
        #expect(BrewStopQuestion(.pin) == nil)
        #expect(BrewStopQuestion(.unpin) == nil)
        #expect(BrewStopQuestion(.setAnalytics) == nil)
        // A service is left in a state its details show once read again.
        #expect(BrewStopQuestion(.service(.stop, ["colima"])) == nil)
    }

    /// Every command that changes something asks first.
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

    /// Adding or removing a source asks, by its name. Trust is one small file: it stops at once.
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

    /// One package is named; several are not listed in a title.
    @Test func namesTheOnePackage() {
        #expect(BrewStopQuestion(.upgrade(["node"], .formula))?.title == "Stop upgrading node?")
        #expect(BrewStopQuestion(.upgrade(["a", "b"], .formula))?.title == "Stop upgrading packages?")
        #expect(BrewStopQuestion(.uninstall(["node"]))?.title == "Stop uninstalling node?")
    }

    /// brew rolls a formula back to its old version, but not a cask: its app may be gone.
    @Test func warnsThatAnAppMayBeMissingOnlyForCasks() {
        let formula = BrewStopQuestion(.upgrade(["node"], .formula))?.message ?? ""
        let cask = BrewStopQuestion(.upgrade(["firefox"], .cask))?.message ?? ""
        let all = BrewStopQuestion(.upgrade([], nil))?.message ?? ""
        #expect(formula.contains("current version"))
        #expect(!formula.contains("missing"))
        #expect(cask.contains("missing"))
        #expect(all.contains("missing"))
    }

    /// A cask install stopped halfway is not rolled back either: part of it may stay.
    @Test func aCaskInstallWarnsThatPartOfItMayStay() {
        let formula = BrewStopQuestion(.install("wget", .formula))?.message ?? ""
        let cask = BrewStopQuestion(.install("firefox", .cask))?.message ?? ""
        #expect(cask.contains("Part of firefox"))
        #expect(!formula.contains("Part of"))
    }
}
