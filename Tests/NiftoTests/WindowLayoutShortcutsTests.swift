// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Window layout shortcuts", .serialized)
struct WindowLayoutShortcutsTests {
    private let store: TemporaryDefaults
    private let hotKeys = FakeHotKeys()
    private let navigation = AppNavigation()
    private let accessibility = FakeAccessibility(.full)
    private let window = FakeWindowAccess()
    private let beeps = Counter()
    private let context: ModuleContext
    private let module: WindowLayoutModule

    private static let leftKey = "window-layout.shortcut.left"
    private static let otherCombo = KeyCombo(keyCode: 0, modifiers: [.control, .shift])
    private static let defaultCombos = Set(WindowAction.allCases.map(\.defaultCombo))

    init() throws {
        store = try TemporaryDefaults()
        context = ModuleContext(
            navigation: navigation, hotKeys: HotKeyCenter(registrar: hotKeys), keyNames: .fake(),
            permissions: PermissionManager(
                readLive: { _ in nil }, accessibility: accessibility, openURL: { _ in },
                notifications: NotificationCenter(), defaults: store.defaults))
        let screens = [0, 1000, 2000].map { CGRect(x: $0, y: 0, width: 1000, height: 800) }
        module = WindowLayoutModule(
            context: context, defaults: store.defaults,
            placer: WindowPlacer(
                access: window, screens: { screens.map { ScreenFrames(frame: $0, visible: $0) } }, pause: window.pause),
            beep: beeps.add)
    }

    private final class Counter {
        private(set) var calls = 0
        func add() { calls += 1 }
    }

    private func press(_ action: WindowAction) throws {
        hotKeys.press(try #require(hotKeys.id(of: action.defaultCombo)))
    }

    @Test func startRegistersEighteen() {
        module.start()
        #expect(hotKeys.registered.count == 18)
        #expect(Set(hotKeys.registered.values) == Self.defaultCombos)
    }

    @Test func storedValuesWin() {
        store.defaults.set("0:5", forKey: Self.leftKey)
        store.defaults.set("none", forKey: "window-layout.shortcut.right")
        module.start()
        #expect(module.shortcut(for: .left) == Self.otherCombo)
        #expect(module.shortcut(for: .right) == nil)
        #expect(hotKeys.registered.count == 17)
        #expect(hotKeys.id(of: Self.otherCombo) != nil)
        #expect(hotKeys.id(of: WindowAction.left.defaultCombo) == nil)
    }

    @Test func unreadableUsesDefault() {
        store.defaults.set("left arrow", forKey: Self.leftKey)
        store.defaults.set(["0:5"], forKey: "window-layout.shortcut.right")
        module.start()
        #expect(module.shortcut(for: .left) == WindowAction.left.defaultCombo)
        #expect(module.shortcut(for: .right) == WindowAction.right.defaultCombo)
    }

    @Test func changeIsKeptAndActive() {
        module.start()
        module.setShortcut(Self.otherCombo, for: .left)
        module.setShortcut(nil, for: .right)
        #expect(hotKeys.id(of: Self.otherCombo) != nil)
        #expect(hotKeys.id(of: WindowAction.left.defaultCombo) == nil)
        #expect(hotKeys.id(of: WindowAction.right.defaultCombo) == nil)

        let relaunched = WindowLayoutModule(context: context, defaults: store.defaults)
        #expect(relaunched.shortcut(for: .left) == Self.otherCombo)
        #expect(relaunched.shortcut(for: .right) == nil)
    }

    @Test(arguments: [
        (WindowAction.left, CGRect(x: 1008, y: 8, width: 488, height: 784)),
        (.previousScreen, CGRect(x: 100, y: 100, width: 300, height: 200)),
        (.nextScreen, CGRect(x: 2100, y: 100, width: 300, height: 200)),
    ])
    func pressPlacesTheWindow(action: WindowAction, frame: CGRect) throws {
        module.start()
        window.frame = CGRect(x: 1100, y: 100, width: 300, height: 200)
        try press(action)
        #expect(window.frame == frame)
        #expect(beeps.calls == 0)
        #expect(navigation.selectedModuleID == nil)
    }

    @Test(arguments: [0, 20])
    func pressUsesMargin(_ margin: Int) throws {
        module.settings.margin = margin
        module.start()
        try press(.left)
        #expect(window.frame.minX == CGFloat(margin))
    }

    @Test func pressReadsMarginEachTime() throws {
        module.settings.margin = 0
        module.start()
        try press(.left)
        let writes = window.writes.count
        module.settings.margin = 20
        #expect(window.writes.count == writes)
        try press(.left)
        #expect(window.frame.minX == 20)
    }

    @Test func pressWithoutAccessOpensPage() throws {
        module.start()
        accessibility.access = .none
        try press(.left)
        #expect(beeps.calls == 1)
        #expect(navigation.selectedModuleID == "window-layout")
        #expect(window.writes.isEmpty)
    }

    @Test(arguments: [AccessibilityAccess.full, .partial])
    func pressRereadsPermission(access: AccessibilityAccess) throws {
        accessibility.access = .none
        context.permissions.refresh()
        #expect(context.permissions.accessibility == .none)
        module.start()
        accessibility.access = access
        try press(.left)
        #expect(!window.writes.isEmpty)
        #expect(beeps.calls == 0)
        #expect(navigation.selectedModuleID == nil)
    }

    @Test func restorePutsTheWindowBackOnce() throws {
        module.start()
        let start = window.frame
        try press(.left)
        try press(.restore)
        #expect(window.frame == start)
        #expect(beeps.calls == 0)

        let writes = window.writes.count
        try press(.restore)
        #expect(beeps.calls == 1)
        #expect(window.writes.count == writes)
    }

    enum Failure: CaseIterable {
        case noWindow, sheet, noPermission, appNotAnswering
    }

    @Test(arguments: Failure.allCases)
    func failedPlaceBeeps(failure: Failure) throws {
        module.start()
        switch failure {
        case .noWindow: window.hasWindow = false
        case .sheet: window.kind = .sheet
        case .noPermission: window.errors[.frame] = .noPermission
        case .appNotAnswering: window.errors[.frame] = .appNotAnswering
        }
        try press(.left)
        #expect(beeps.calls == 1)
        #expect(navigation.selectedModuleID == nil)
    }

    @Test func offRemovesKeepsKeys() throws {
        store.defaults.set(["window-layout"], forKey: "enabledModules")
        store.defaults.set("0:5", forKey: Self.leftKey)
        let entry = ModuleEntry(descriptor: WindowLayoutModule.descriptor, make: { [module] _ in module })
        let registry = ModuleRegistry(entries: [entry], context: context, defaults: store.defaults)
        #expect(hotKeys.registered.count == 18)
        let id = try #require(hotKeys.id(of: Self.otherCombo))

        registry.setEnabled("window-layout", false)
        #expect(hotKeys.registered.isEmpty)
        #expect(store.defaults.string(forKey: Self.leftKey) == "0:5")
        hotKeys.press(id)
        #expect(window.writes.isEmpty)
    }

    @Test func everyActionHasAFrenchName() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Resources/fr.lproj/Localizable.strings")
        let names = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String])
        for action in WindowAction.allCases {
            #expect(names[action.title.key] != nil, "\(action.title.key)")
        }
    }
}
