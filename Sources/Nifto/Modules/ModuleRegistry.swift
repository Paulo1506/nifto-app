// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import Observation

/// Knows which modules exist, which are turned on (saved between launches),
/// and owns the running instances.
///
/// A module runs when it is **on** (the user's choice) **and available** (built, and what it
/// needs is on this Mac). A module that is off or unavailable is never created. An unavailable
/// module keeps the user's choice: it starts as soon as its requirement is met.
@Observable
final class ModuleRegistry {
    let entries: [ModuleEntry]
    /// The user's choice, whatever the availability.
    private(set) var enabledIDs: Set<String>
    /// Modules that are built but cannot run on this Mac right now, with the reason.
    private var unmet: [String: UnmetRequirement] = [:]
    private var instances: [String: any NiftoModule] = [:]

    @ObservationIgnored private let context: ModuleContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let readMenuKeys: () -> Set<MenuKey>
    @ObservationIgnored private let keyCharacter: @MainActor (UInt32) -> String?
    private static let enabledKey = "enabledModules"

    /// `menuKeys` reads the menu bar, and `keyCharacter` gives the character a key prints without modifiers.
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
            // First launch: each module's own default.
            enabledIDs = Set(entries.filter { $0.descriptor.enabledByDefault }.map(\.id)).intersection(builtIDs)
        }

        refreshAvailability()
    }

    /// Checks again what each module needs (e.g. Homebrew installed or removed since launch),
    /// then starts or stops modules to match. Cheap: call it when a module list is shown.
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

    /// Built and available: its switch can be used.
    func canBeTurnedOn(_ id: String) -> Bool {
        entries.contains { $0.id == id && $0.make != nil } && unmet[id] == nil
    }

    /// Why a built module cannot run on this Mac, or `nil` when it can.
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

    /// The running instance of a module, or `nil` if it is off.
    func module(_ id: String) -> (any NiftoModule)? {
        instances[id]
    }

    /// Available modules that are on, in catalog order.
    var enabledModules: [any NiftoModule] {
        entries.compactMap { instances[$0.id] }
    }

    /// What Nifto's menus use: the menu bar as it is now, and the menu of every module, shown or not. Read at each call,
    /// since the menus and the keyboard layout can change.
    var niftoMenuTaken: Set<KeyCombo> {
        let keys = entries.reduce(into: readMenuKeys()) { $0.formUnion($1.menuKeys) }
        return MenuKeyCombos.combos(for: keys) { keyCharacter($0) }
    }

    /// The question to ask before quitting, from the first module that would leave something
    /// half done; `nil` when Nifto can quit without asking.
    var quitQuestion: QuitQuestion? {
        enabledModules.lazy.compactMap(\.quitQuestion).first
    }

    /// Stops every module that is on before Nifto quits, and returns once their work has ended.
    /// A module turned off just before is not waited for.
    func stopForQuit() async {
        for module in enabledModules {
            await module.stopForQuit()
        }
    }

    /// Modules (any availability) that need a given permission.
    func modules(requiring permission: Permission) -> [ModuleDescriptor] {
        entries.map(\.descriptor).filter { $0.permissions.contains(permission) }
    }

    /// Whether at least one module that is on needs this permission.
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
