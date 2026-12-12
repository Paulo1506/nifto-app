// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Nifto

/// The Settings window opens on the page last viewed (HIG › Settings › macOS), so the page is
/// stored as text and read back.
@Suite("Settings page")
struct SettingsPageTests {
    @Test(arguments: [
        SettingsView.Page.general, .modules, .permissions, .module("homebrew"), .module("a:b"),
    ])
    func aPageIsReadBackAsStored(page: SettingsView.Page) {
        #expect(SettingsView.Page(rawValue: page.rawValue) == page)
    }

    /// Nothing stored yet, or a value from another version: the window opens on General.
    @Test(arguments: ["", "unknown", "module:"])
    func anUnknownValueIsNoPage(stored: String) {
        #expect(SettingsView.Page(rawValue: stored) == nil)
    }

    /// A module turned off since, or with no settings: the window opens on General.
    @Test func aModuleWithoutSettingsOpensGeneral() {
        #expect(SettingsView.Page.module("homebrew").resolved { _ in false } == .general)
        #expect(SettingsView.Page.module("homebrew").resolved { _ in true } == .module("homebrew"))
        #expect(SettingsView.Page.modules.resolved { _ in false } == .modules)
    }
}

/// Settings › General shows the language button and the source code link only when their
/// address is valid: both must be, or a row disappears without a word.
@Suite("Settings links")
struct SettingsLinksTests {
    @Test func bothAddressesAreValid() {
        #expect(AppInfo.languageSettingsURL?.scheme == "x-apple.systempreferences")
        #expect(AppInfo.repositoryURL?.host() == "github.com")
    }
}
