// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import Observation
import SwiftUI
import os

@Observable
final class WindowLayoutModule: NiftoModule {

    var descriptor: ModuleDescriptor { Self.descriptor }

    /// The tab shown. Kept here because the main window makes a new page each time the module is
    /// selected; not saved, so a new launch starts on the first tab.
    var selectedTab: WindowLayoutTab = .quick

    let settings: WindowLayoutSettings

    @ObservationIgnored private let context: ModuleContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let placer: WindowPlacer
    @ObservationIgnored private let beep: () -> Void
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "window-layout")

    init(
        context: ModuleContext, defaults: UserDefaults = .standard, placer: WindowPlacer = WindowPlacer(),
        beep: @escaping () -> Void = { NSSound.beep() }
    ) {
        self.context = context
        self.defaults = defaults
        settings = WindowLayoutSettings(defaults: defaults)
        self.placer = placer
        self.beep = beep
    }

    func start() {
        for action in WindowAction.allCases { register(action) }
    }

    func stop() {}

    func makeMainView() -> AnyView {
        AnyView(WindowLayoutPage(model: self))
    }

    func makeSettingsView() -> AnyView? {
        AnyView(WindowLayoutSettingsView(settings: settings))
    }

    func shortcut(for action: WindowAction) -> KeyCombo? {
        let key = Self.storageKey(for: action)
        guard let value = defaults.object(forKey: key) else { return action.defaultCombo }
        switch (value as? String).map(StoredShortcut.init(storageString:)) ?? .unreadable {
        case .combo(let combo): return combo
        case .cleared: return nil
        case .unreadable:
            Self.logger.error("Cannot read \(key, privacy: .public): the default shortcut is used")
            return action.defaultCombo
        }
    }

    func setShortcut(_ combo: KeyCombo?, for action: WindowAction) {
        let stored = combo.map(StoredShortcut.combo) ?? .cleared
        defaults.set(stored.storageString, forKey: Self.storageKey(for: action))
        register(action)
    }

    private static func storageKey(for action: WindowAction) -> String {
        StoredShortcut.key(moduleID: descriptor.id, actionID: action.rawValue)
    }

    private func register(_ action: WindowAction) {
        let placement = action.placement
        let owner = ShortcutOwner(
            moduleID: Self.descriptor.id, actionID: action.rawValue, name: String(localized: action.title))
        context.hotKeys.set(shortcut(for: action), for: owner) { [weak self] in self?.perform(placement) }
    }

    private func perform(_ placement: WindowAction.Placement) {
        context.permissions.refresh()
        guard context.permissions.accessibility != .none else {
            beep()
            context.navigation.showOwnPage(of: self)
            return
        }
        let outcome =
            switch placement {
            case .zone(let zone): placer.placeFront(in: zone, margin: CGFloat(settings.margin))
            case .previousScreen: placer.moveFront(toNextScreen: false)
            case .nextScreen: placer.moveFront(toNextScreen: true)
            case .restore: placer.restoreFront()
            }
        if outcome != .placed { beep() }
    }
}
