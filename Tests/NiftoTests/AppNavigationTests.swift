// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoTestSupport
import SwiftUI
import Testing

@testable import Nifto

private final class FakeModule: NiftoModule {
    let descriptor: ModuleDescriptor

    static func descriptor(id: String, enabledByDefault: Bool = true) -> ModuleDescriptor {
        ModuleDescriptor(
            id: id, name: "Fake", summary: "Fake", symbol: "circle", permissions: [],
            enabledByDefault: enabledByDefault)
    }

    init(id: String) { descriptor = Self.descriptor(id: id) }

    func start() {}
    func stop() {}
    func makeMainView() -> AnyView { AnyView(EmptyView()) }
    func makeSettingsView() -> AnyView? { nil }
}

@MainActor
@Suite("AppNavigation", .serialized)
struct AppNavigationTests {
    private let store: TemporaryDefaults
    private let navigation = AppNavigation()

    init() throws { store = try TemporaryDefaults() }

    /// "a" and "b" run, "off" is built but off.
    private func makeRegistry() -> ModuleRegistry {
        let entries = [("a", true), ("b", true), ("off", false)].map { id, isOn in
            ModuleEntry(
                descriptor: FakeModule.descriptor(id: id, enabledByDefault: isOn), make: { _ in FakeModule(id: id) })
        }
        return ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
    }

    @Test func selectPicksARunningModule() {
        navigation.select(moduleID: "b", in: makeRegistry())
        #expect(navigation.selectedModuleID == "b")
    }

    @Test(arguments: ["zzz", "off"])
    func unknownOrOffModuleKeepsSelection(id: String) {
        navigation.selectedModuleID = "a"
        navigation.select(moduleID: id, in: makeRegistry())
        #expect(navigation.selectedModuleID == "a")
    }

    @Test func turningOffTheSelectedModuleSelectsARunningOne() {
        let registry = makeRegistry()
        navigation.selectedModuleID = "b"
        registry.setEnabled("b", false)
        navigation.selectRunningModule(in: registry)
        #expect(navigation.selectedModuleID == "a")
    }

    @Test func aRunningSelectionIsKept() {
        navigation.selectedModuleID = "b"
        navigation.selectRunningModule(in: makeRegistry())
        #expect(navigation.selectedModuleID == "b")
    }

    @Test func nothingIsSelectedWhenNoModuleRuns() {
        let registry = makeRegistry()
        navigation.selectedModuleID = "a"
        for id in ["a", "b"] { registry.setEnabled(id, false) }
        navigation.selectRunningModule(in: registry)
        #expect(navigation.selectedModuleID == nil)
    }

    /// No window action is attached here: the page is still selected.
    @Test func showOwnPageSelectsThatModule() throws {
        navigation.selectedModuleID = "a"
        let module = try #require(makeRegistry().module("b"))
        navigation.showOwnPage(of: module)
        #expect(navigation.selectedModuleID == "b")
    }
}
