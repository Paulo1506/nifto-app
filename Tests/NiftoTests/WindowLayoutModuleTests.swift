// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import SwiftUI
import Testing

@testable import Nifto

@MainActor
@Suite("WindowLayoutModule", .serialized)
struct WindowLayoutModuleTests {
    private let store: TemporaryDefaults

    init() throws { store = try TemporaryDefaults() }

    private var context: ModuleContext {
        ModuleContext(
            navigation: AppNavigation(), hotKeys: HotKeyCenter(registrar: FakeHotKeys()), keyNames: .fake(),
            permissions: PermissionManager(readLive: { _ in nil }))
    }

    private func makeModule() -> WindowLayoutModule {
        WindowLayoutModule(context: context, defaults: store.defaults)
    }

    /// The id is the one users' choices are saved under. A module that needs a permission stays
    /// off until the user turns it on.
    @Test func descriptorMatchesCatalogueRules() {
        let descriptor = WindowLayoutModule.descriptor
        #expect(descriptor.id == "window-layout")
        #expect(descriptor.name.key == "Windows")
        #expect(descriptor.summary.key == "Snap windows to halves, thirds and quarters")
        #expect(descriptor.symbol == "rectangle.split.2x1")
        #expect(descriptor.permissions == [.accessibility])
        #expect(!descriptor.enabledByDefault)
    }

    @Test func registryCreatesTheModule() {
        store.defaults.set(["window-layout"], forKey: "enabledModules")
        let entry = ModuleEntry(
            descriptor: WindowLayoutModule.descriptor,
            make: { [store] in WindowLayoutModule(context: $0, defaults: store.defaults) })
        let registry = ModuleRegistry(entries: [entry], context: context, defaults: store.defaults)
        #expect(registry.module("window-layout") is WindowLayoutModule)
    }

    @Test func startsOnQuickTab() {
        #expect(makeModule().selectedTab == .quick)
    }

    @Test func hasSettingsPage() {
        #expect(makeModule().makeSettingsView() != nil)
    }

    @Test func tabLivesInModule() {
        let module = makeModule()
        WindowLayoutPage(model: module).selection.wrappedValue = .saved
        #expect(module.selectedTab == .saved)
        #expect(WindowLayoutPage(model: module).selection.wrappedValue == .saved)
    }
}
