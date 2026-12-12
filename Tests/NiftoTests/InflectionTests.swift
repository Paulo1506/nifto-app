// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import Nifto

/// Text built as a `String` (the menu bar badge, the maintenance summary) agrees with its count.
@Suite("Grammar agreement in strings")
struct InflectionTests {
    @Test func aStringAgreesWithItsCount() {
        #expect(String(inflecting: "^[\(1) update](inflect: true) available") == "1 update available")
        #expect(String(inflecting: "^[\(3) update](inflect: true) available") == "3 updates available")
    }

    /// Why the helper exists: `String(localized:)` returns the markup as written.
    @Test func stringLocalizedLeavesTheMarkup() {
        #expect(String(localized: "^[\(3) update](inflect: true) available").contains("inflect"))
    }
}
