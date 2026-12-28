// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import Nifto

@Suite("Settings page")
struct SettingsPageTests {
    @Test(arguments: [
        SettingsView.Page.general, .modules, .permissions, .module("homebrew"), .module("a:b"),
    ])
    func aPageIsReadBackAsStored(page: SettingsView.Page) {
        #expect(SettingsView.Page(rawValue: page.rawValue) == page)
    }

    @Test(arguments: ["", "unknown", "module:"])
    func anUnknownValueIsNoPage(stored: String) {
        #expect(SettingsView.Page(rawValue: stored) == nil)
    }

    @Test func aModuleWithoutSettingsOpensGeneral() {
        #expect(SettingsView.Page.module("homebrew").resolved { _ in false } == .general)
        #expect(SettingsView.Page.module("homebrew").resolved { _ in true } == .module("homebrew"))
        #expect(SettingsView.Page.modules.resolved { _ in false } == .modules)
    }
}
