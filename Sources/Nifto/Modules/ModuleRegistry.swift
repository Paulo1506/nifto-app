// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import Observation

/// An unavailable module keeps the user's choice: it starts as soon as its requirement is met.
@Observable
final class ModuleRegistry {
    let entries: [ModuleEntry]
    private(set) var enabledIDs: Set<String>
    private var unmet: [String: UnmetRequirement] = [:]
    private var instances: [String: any NiftoModule] = [:]

    @ObservationIgnored private let context: ModuleContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let readMenuKeys: () -> Set<MenuKey>
    @ObservationIgnored private let keyCharacter: @MainActor (UInt32) -> String?
    private static let enabledKey = "enabledModules"

    init(
        entries: [ModuleEntry],
        context: ModuleContext = ModuleContext(
            navigation: AppNavigation(), hotKeys: HotKeyCenter(), keyNames: KeyNames(),
            permissions: PermissionManager()),
        defaults: UserDefaults = .standard,
        menuKeys: @escaping () -> Set<MenuKey> = { MainMenuKeys.read(NSApp.mainMenu) },
        keyCharacter: @escaping @MainActor (UInt32) -> String? = KeyNames.liveCharacter
    ) {
        self.entries = entries
        self.context = context
        self.defaults = defaults
        readMenuKeys = menuKeys
        self.keyCharacter = keyCharacter

        let builtIDs = Set(entries.filter { $0.make != nil }.map(\.id))
        if let saved = defaults.stringArray(forKey: Self.enabledKey) {
            enabledIDs = Set(saved).intersection(builtIDs)
        } else {
            enabledIDs = Set(entries.filter { $0.descriptor.enabledByDefault }.map(\.id)).intersection(builtIDs)
        }

        refreshAvailability()
    }

    func refreshAvailability() {
        for entry in entries where entry.make != nil {
            // Assigning an equal value would still redraw every view that reads `unmet`.
            let requirement = entry.requirement()
            if unmet[entry.id] != requirement { unmet[entry.id] = requirement }
            if canRun(entry) {
                startModule(entry)
            } else {
                stopModule(entry.id)
            }
        }
    }

    func canBeTurnedOn(_ id: String) -> Bool {
        entries.contains { $0.id == id && $0.make != nil } && unmet[id] == nil
    }

    func unmetRequirement(_ id: String) -> UnmetRequirement? {
        unmet[id]
    }

    func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let entry = entries.first(where: { $0.id == id }), entry.make != nil else { return }
        guard enabled != isEnabled(id) else { return }
        guard !enabled || unmet[id] == nil else { return }  // nothing to turn on: it cannot run

        if enabled {
            enabledIDs.insert(id)
            startModule(entry)
        } else {
            enabledIDs.remove(id)
            stopModule(id)
        }
        defaults.set(enabledIDs.sorted(), forKey: Self.enabledKey)
    }

    func module(_ id: String) -> (any NiftoModule)? {
        instances[id]
    }

    var enabledModules: [any NiftoModule] {
        entries.compactMap { instances[$0.id] }
    }

    /// The menu of every module counts, shown or not. Read at each call, since the menus and the keyboard layout can
    /// change.
    var niftoMenuTaken: Set<KeyCombo> {
        let keys = entries.reduce(into: readMenuKeys()) { $0.formUnion($1.menuKeys) }
        return MenuKeyCombos.combos(for: keys) { keyCharacter($0) }
    }

    var quitQuestion: QuitQuestion? {
        enabledModules.lazy.compactMap(\.quitQuestion).first
    }

    /// A module turned off just before is not waited for.
    func stopForQuit() async {
        context.hotKeys.shutDown()
        for module in enabledModules {
            await module.stopForQuit()
        }
    }

    func modules(requiring permission: Permission) -> [ModuleDescriptor] {
        entries.map(\.descriptor).filter { $0.permissions.contains(permission) }
    }

    func isPermissionNeeded(_ permission: Permission) -> Bool {
        enabledModules.contains { $0.descriptor.permissions.contains(permission) }
    }

    private func canRun(_ entry: ModuleEntry) -> Bool {
        entry.make != nil && enabledIDs.contains(entry.id) && unmet[entry.id] == nil
    }

    private func startModule(_ entry: ModuleEntry) {
        guard instances[entry.id] == nil, canRun(entry), let make = entry.make else { return }
        let module = make(context)
        instances[entry.id] = module
        module.start()
    }

    private func stopModule(_ id: String) {
        instances[id]?.stop()
        instances[id] = nil
        context.hotKeys.unregisterAll(moduleID: id)
    }
}
