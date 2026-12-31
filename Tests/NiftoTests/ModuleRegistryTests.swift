// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import SwiftUI
import Testing

@testable import Nifto

private final class FakeModule: NiftoModule {
    static var created = 0
    let descriptor: ModuleDescriptor
    private(set) var isRunning = false

    static func descriptor(id: String, enabledByDefault: Bool = true) -> ModuleDescriptor {
        ModuleDescriptor(
            id: id, name: "Fake", summary: "Fake", symbol: "circle",
            permissions: [.accessibility], enabledByDefault: enabledByDefault
        )
    }

    init(id: String) {
        descriptor = Self.descriptor(id: id)
        Self.created += 1
    }

    var quitQuestion: QuitQuestion?
    var onStop: () -> Void = {}

    func start() { isRunning = true }
    func stop() {
        isRunning = false
        onStop()
    }
    func makeMainView() -> AnyView { AnyView(EmptyView()) }
    func makeSettingsView() -> AnyView? { nil }
}

@MainActor
@Suite("ModuleRegistry", .serialized)
struct ModuleRegistryTests {

    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private var entries: [ModuleEntry] {
        [
            ModuleEntry(descriptor: FakeModule.descriptor(id: "a"), make: { _ in FakeModule(id: "a") }),
            .planned(
                ModuleDescriptor(
                    id: "planned", name: "Planned", summary: "Later", symbol: "circle",
                    permissions: [.screenRecording], enabledByDefault: false
                ),
                expected: .later
            ),
        ]
    }

    private final class Requirement {
        var isMet: Bool
        init(isMet: Bool) { self.isMet = isMet }

        func check() -> UnmetRequirement? {
            isMet ? nil : UnmetRequirement(message: "Tool missing", actionTitle: "Get it", url: nil)
        }
    }

    private func entry(_ id: String, requirement: Requirement) -> ModuleEntry {
        ModuleEntry(
            descriptor: FakeModule.descriptor(id: id), requirement: requirement.check, make: { _ in FakeModule(id: id) }
        )
    }

    @Test func menuKeysOfEveryModuleAreTaken() {
        let entries = [
            ModuleEntry(
                descriptor: FakeModule.descriptor(id: "on"), menuKeys: [MenuKey("s", modifiers: .command)],
                make: { _ in FakeModule(id: "on") }
            ),
            ModuleEntry(
                descriptor: FakeModule.descriptor(id: "off", enabledByDefault: false),
                menuKeys: [MenuKey("d", modifiers: .command)],
                make: { _ in FakeModule(id: "off") }),
        ]
        let registry = ModuleRegistry(
            entries: entries, context: .fake(), defaults: store.defaults, menuKeys: { [] },
            keyCharacter: { [1: "s", 2: "d"][$0] })
        #expect(registry.isEnabled("on") && !registry.isEnabled("off"))
        #expect(
            registry.niftoMenuTaken == [
                KeyCombo(keyCode: 1, modifiers: .command), KeyCombo(keyCode: 2, modifiers: .command),
            ])
    }

    @Test func appMenuKeysAreTaken() {
        let settings = MenuKey(",", modifiers: .command)
        let registry = ModuleRegistry(
            entries: [], context: .fake(), defaults: store.defaults, menuKeys: { [settings] },
            keyCharacter: { [43: ",", 0: "a"][$0] })
        #expect(registry.niftoMenuTaken == [KeyCombo(keyCode: 43, modifiers: .command)])
    }

    private final class Keyboard {
        var characters: [UInt32: String] = [12: "q", 0: "a"]
    }

    @Test func menuKeysFollowTheLayout() {
        let quit = MenuKey("q", modifiers: .command)
        let keyboard = Keyboard()
        let registry = ModuleRegistry(
            entries: [], context: .fake(), defaults: store.defaults, menuKeys: { [quit] },
            keyCharacter: { keyboard.characters[$0] })
        #expect(registry.niftoMenuTaken == [KeyCombo(keyCode: 12, modifiers: .command)])
        keyboard.characters = [12: "a", 0: "q"]
        #expect(registry.niftoMenuTaken == [KeyCombo(keyCode: 0, modifiers: .command)])
    }

    @Test func registryPassesItsContextToMake() {
        let navigation = AppNavigation()
        var kept: AppNavigation?
        let entry = ModuleEntry(
            descriptor: FakeModule.descriptor(id: "a"),
            make: { context in
                kept = context.navigation
                return FakeModule(id: "a")
            })
        _ = ModuleRegistry(
            entries: [entry],
            context: .fake(navigation: navigation),
            defaults: store.defaults)
        #expect(kept === navigation)
    }

    @Test func moduleReachesItsFolder() throws {
        var folder: URL?
        let entry = ModuleEntry(
            descriptor: FakeModule.descriptor(id: "a"),
            make: { context in
                folder = try? context.storage.directory(for: "a")
                return FakeModule(id: "a")
            })
        let storage = ModuleStorage(applicationSupport: store.directory, bundleID: "com.example.app")
        _ = ModuleRegistry(entries: [entry], context: .fake(storage: storage), defaults: store.defaults)

        let reached = try #require(folder)
        #expect(reached.path == store.directory.appending(path: "com.example.app/a").path)
        #expect(FileManager.default.fileExists(atPath: reached.path))
    }

    @Test func startingAModuleCreatesNoFolder() {
        let support = store.directory.appending(path: "support")
        let storage = ModuleStorage(applicationSupport: support, bundleID: "com.example.app")
        let registry = ModuleRegistry(entries: entries, context: .fake(storage: storage), defaults: store.defaults)

        #expect(registry.module("a") != nil)
        #expect(!FileManager.default.fileExists(atPath: support.path))
    }

    @Test func registryStopRemovesKeys() {
        let hotKeys = FakeHotKeys()
        let center = HotKeyCenter(registrar: hotKeys)
        let registry = ModuleRegistry(entries: entries, context: .fake(hotKeys: center), defaults: store.defaults)
        let owner = ShortcutOwner(moduleID: "a", actionID: "left", name: "Left")
        center.set(KeyCombo(keyCode: 123, modifiers: [.control, .option]), for: owner) {}
        #expect(hotKeys.registered.count == 1)

        registry.setEnabled("a", false)
        #expect(hotKeys.registered.isEmpty)
        #expect(center.registration(of: owner) == .none)
    }

    @Test func quittingAsksTheRunningModulesThenStopsThem() async throws {
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        let module = try #require(registry.module("a") as? FakeModule)
        #expect(registry.quitQuestion == nil)

        module.quitQuestion = QuitQuestion(title: "Stop?", message: "Something stays half done.")
        #expect(registry.quitQuestion?.title == "Stop?")

        await registry.stopForQuit()
        #expect(!module.isRunning)
    }

    @Test func quittingRemovesShortcuts() async throws {
        let hotKeys = FakeHotKeys()
        let center = HotKeyCenter(registrar: hotKeys)
        let registry = ModuleRegistry(entries: entries, context: .fake(hotKeys: center), defaults: store.defaults)
        let module = try #require(registry.module("a") as? FakeModule)
        center.set(
            KeyCombo(keyCode: 123, modifiers: [.control, .option]),
            for: ShortcutOwner(moduleID: "a", actionID: "left", name: "Left")
        ) {}
        var registeredAtStop: Int?
        module.onStop = { registeredAtStop = hotKeys.registered.count }

        await registry.stopForQuit()
        #expect(registeredAtStop == 0)
    }

    @Test func firstLaunchFollowsEachModulesDefault() throws {
        let entries = [
            ModuleEntry(descriptor: FakeModule.descriptor(id: "on"), make: { _ in FakeModule(id: "on") }),
            ModuleEntry(
                descriptor: FakeModule.descriptor(id: "off", enabledByDefault: false),
                make: { _ in FakeModule(id: "off") }),
        ]
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        #expect(registry.isEnabled("on"))
        #expect(!registry.isEnabled("off"))
        #expect(registry.module("off") == nil)
    }

    @Test func anUnavailableModuleIsNotCreatedButKeepsTheUsersChoice() throws {
        FakeModule.created = 0
        let registry = ModuleRegistry(
            entries: [entry("a", requirement: Requirement(isMet: false))], context: .fake(), defaults: store.defaults)
        #expect(registry.isEnabled("a"))
        #expect(registry.unmetRequirement("a") != nil)
        #expect(registry.module("a") == nil)
        #expect(FakeModule.created == 0)
    }

    @Test func anUnavailableModuleCannotBeTurnedOn() throws {
        let defaults = store.defaults
        defaults.set([String](), forKey: "enabledModules")
        let registry = ModuleRegistry(
            entries: [entry("a", requirement: Requirement(isMet: false))], context: .fake(), defaults: defaults)
        registry.setEnabled("a", true)
        #expect(!registry.isEnabled("a"))
    }

    @Test func aModuleStartsOnceItsRequirementIsMet() throws {
        let requirement = Requirement(isMet: false)
        let registry = ModuleRegistry(
            entries: [entry("a", requirement: requirement)], context: .fake(), defaults: store.defaults)

        requirement.isMet = true
        registry.refreshAvailability()
        #expect(registry.unmetRequirement("a") == nil)
        #expect((registry.module("a") as? FakeModule)?.isRunning == true)
    }

    @Test func aModuleStopsWhenItsRequirementGoesAway() throws {
        let requirement = Requirement(isMet: true)
        let registry = ModuleRegistry(
            entries: [entry("a", requirement: requirement)], context: .fake(), defaults: store.defaults)
        let module = registry.module("a") as? FakeModule

        requirement.isMet = false
        registry.refreshAvailability()
        #expect(module?.isRunning == false)
        #expect(registry.module("a") == nil)
        #expect(registry.isEnabled("a"))  // back as soon as the tool is back
    }

    @Test func firstLaunchTurnsOnAvailableModulesOnly() throws {
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        #expect(registry.isEnabled("a"))
        #expect(!registry.isEnabled("planned"))
        #expect((registry.module("a") as? FakeModule)?.isRunning == true)
    }

    @Test func turningOffStopsAndReleasesTheModule() throws {
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        let module = registry.module("a") as? FakeModule
        registry.setEnabled("a", false)
        #expect(module?.isRunning == false)
        #expect(registry.module("a") == nil)
    }

    @Test func choiceIsSavedBetweenLaunches() throws {
        let defaults = store.defaults
        ModuleRegistry(entries: entries, context: .fake(), defaults: defaults).setEnabled("a", false)

        FakeModule.created = 0
        let relaunched = ModuleRegistry(entries: entries, context: .fake(), defaults: defaults)
        #expect(!relaunched.isEnabled("a"))
        #expect(FakeModule.created == 0)  // a module that is off is never created
    }

    @Test func turningOffThenOnKeepsTheModuleSettings() throws {
        let defaults = store.defaults
        defaults.set(true, forKey: "a.someSetting")
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: defaults)

        registry.setEnabled("a", false)
        #expect(defaults.object(forKey: "a.someSetting") as? Bool == true)

        registry.setEnabled("a", true)
        #expect(defaults.object(forKey: "a.someSetting") as? Bool == true)
        #expect((registry.module("a") as? FakeModule)?.isRunning == true)
    }

    @Test func plannedModulesCannotBeTurnedOn() throws {
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        registry.setEnabled("planned", true)
        #expect(!registry.isEnabled("planned"))
    }

    /// A saved list may name a module that is only planned (e.g. edited by hand) or that a
    /// later version removed: such an ID must not count as on.
    @Test func ignoresSavedIDsOfModulesThatAreNotBuilt() throws {
        let defaults = store.defaults
        defaults.set(["a", "planned", "removed"], forKey: "enabledModules")
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: defaults)
        #expect(registry.enabledIDs == ["a"])
        #expect(!registry.isEnabled("planned"))
    }

    @Test func canBeTurnedOnOnlyWhenTheRequirementIsMet() throws {
        let requirement = Requirement(isMet: false)
        let registry = ModuleRegistry(
            entries: [entry("a", requirement: requirement)], context: .fake(), defaults: store.defaults)
        #expect(!registry.canBeTurnedOn("a"))

        requirement.isMet = true
        registry.refreshAvailability()
        #expect(registry.canBeTurnedOn("a"))
        #expect(!registry.canBeTurnedOn("unknown"))
    }

    /// The menu bar panel lists modules in catalog order, not in a dictionary's random order.
    @Test func enabledModulesKeepTheCatalogOrder() throws {
        let ids = (0..<12).map { "m\($0)" }
        let entries = ids.map { id in
            ModuleEntry(descriptor: FakeModule.descriptor(id: id), make: { _ in FakeModule(id: id) })
        }
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        #expect(registry.enabledModules.map(\.descriptor.id) == ids)
    }

    @Test func permissionIsNeededOnlyByModulesThatAreOn() throws {
        let registry = ModuleRegistry(entries: entries, context: .fake(), defaults: store.defaults)
        #expect(registry.isPermissionNeeded(.accessibility))
        #expect(!registry.isPermissionNeeded(.screenRecording))
        registry.setEnabled("a", false)
        #expect(!registry.isPermissionNeeded(.accessibility))
    }
}
