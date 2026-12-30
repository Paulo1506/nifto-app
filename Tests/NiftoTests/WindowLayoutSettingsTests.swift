// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Window layout settings", .serialized)
struct WindowLayoutSettingsTests {
    private let store: TemporaryDefaults
    private static let key = "window-layout.margin"

    init() throws { store = try TemporaryDefaults() }

    private var storedValue: Int? { store.defaults.object(forKey: Self.key) as? Int }

    @Test func defaultIsEight() {
        #expect(WindowLayoutSettings(defaults: store.defaults).margin == 8)
        #expect(storedValue == nil)
    }

    @Test(arguments: [(50, 40), (-3, 0), (12, 12)])
    func clampsStoredValue(_ stored: Int, _ margin: Int) {
        store.defaults.set(stored, forKey: Self.key)
        #expect(WindowLayoutSettings(defaults: store.defaults).margin == margin)
    }

    @Test(arguments: ["abc", "12"])
    func unreadableIsDefault(_ stored: String) {
        store.defaults.set(stored, forKey: Self.key)
        #expect(WindowLayoutSettings(defaults: store.defaults).margin == 8)
    }

    @Test(arguments: [true, false])
    func aStoredBooleanIsDefault(_ stored: Bool) {
        store.defaults.set(stored, forKey: Self.key)
        #expect(WindowLayoutSettings(defaults: store.defaults).margin == 8)
    }

    @Test func writesKey() {
        WindowLayoutSettings(defaults: store.defaults).margin = 12
        #expect(storedValue == 12)
        #expect(WindowLayoutSettings(defaults: store.defaults).margin == 12)
    }

    @Test(arguments: [(99, 40), (-5, 0)])
    func clampsWrittenValue(_ written: Int, _ margin: Int) {
        let settings = WindowLayoutSettings(defaults: store.defaults)
        settings.margin = written
        #expect(settings.margin == margin)
        #expect(storedValue == margin)
    }
}
