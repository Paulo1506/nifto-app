// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Nifto

/// Settings › General shows the language button and the source code link only when their
/// address is valid: both must be, or a row disappears without a word.
@Suite("Settings links")
struct SettingsLinksTests {
    @Test func bothAddressesAreValid() {
        #expect(AppInfo.languageSettingsURL?.scheme == "x-apple.systempreferences")
        #expect(AppInfo.repositoryURL?.host() == "github.com")
    }
}
