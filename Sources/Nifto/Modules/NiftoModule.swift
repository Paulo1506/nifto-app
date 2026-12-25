// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// What a module receives when the registry creates it. Small on purpose: one field per shared
/// service.
struct ModuleContext {
    let navigation: AppNavigation
    let hotKeys: HotKeyCenter
    let keyNames: KeyNames
    let permissions: PermissionManager
}

/// Whether a module is built, or only announced. The one place that decides it.
enum ModuleAvailability {
    /// Built: how to create it when it is turned on.
    case built(make: (ModuleContext) -> any NiftoModule)
    /// Announced but not built: nothing to create.
    case planned(PlannedRelease)
}

/// When a planned module is expected. No version number: it is chosen only when a release is
/// published, and the plan can change until then.
enum PlannedRelease {
    /// Planned for an upcoming version.
    case soon
    /// An idea further away, with no date.
    case later

    /// The badge text.
    var label: LocalizedStringResource {
        switch self {
        case .soon: "Soon"
        case .later: "Later"
        }
    }

    /// The badge tooltip.
    var help: LocalizedStringResource {
        switch self {
        case .soon: "Planned for an upcoming version"
        case .later: "Planned, no date yet"
        }
    }
}

/// Why a module that is built cannot run on this Mac right now: a tool it needs is missing.
/// It shows instead of the on/off switch, with a way to fix it.
struct UnmetRequirement: Equatable {
    /// What is missing, e.g. "Homebrew is not installed".
    let message: LocalizedStringResource
    /// Label of the link that fixes it, e.g. "Get Homebrew".
    let actionTitle: LocalizedStringResource
    let url: URL?
}

/// Static description of a module: known before the module is ever loaded.
struct ModuleDescriptor: Identifiable {
    let id: String
    let name: LocalizedStringResource
    let summary: LocalizedStringResource
    /// SF Symbol name.
    let symbol: String
    let permissions: [Permission]
    /// On at first launch? Yes only for a module that needs no permission, is useful to most
    /// people and does no unrequested background or network work. Every module states it.
    let enabledByDefault: Bool
}

/// What Nifto asks before quitting, when quitting now would cut short work that may leave
/// something half done.
struct QuitQuestion {
    let title: String
    let message: String
}

/// A Nifto feature. Modules know nothing about each other; the registry
/// creates a module only when it is turned on, and stops it when turned off.
protocol NiftoModule: AnyObject {
    var descriptor: ModuleDescriptor { get }
    /// Called when the module is turned on (or at launch if it was on).
    func start()
    /// Called when the module is turned off: release resources, stop work.
    func stop()
    /// Content shown in the main window when the module is selected in the sidebar.
    /// One screen per module: the sidebar lists modules, never their parts.
    func makeMainView() -> AnyView
    /// Page shown in the Settings window, if the module has settings.
    func makeSettingsView() -> AnyView?
    /// Short live status shown under the module name in the menu bar panel
    /// (e.g. "3 updates available"), or `nil`.
    var statusBadge: String? { get }
    /// Count shown next to the module in the sidebar (like unread mail), 0 for none.
    var sidebarBadge: Int { get }
    /// What quitting now would cut short, asked before Nifto quits; `nil` when nothing would be
    /// left half done.
    var quitQuestion: QuitQuestion? { get }
    /// Called before Nifto quits: stops the work, and returns once it has really ended.
    func stopForQuit() async
}

extension NiftoModule {
    var statusBadge: String? { nil }
    var sidebarBadge: Int { 0 }
    var quitQuestion: QuitQuestion? { nil }
    func stopForQuit() async { stop() }
}

/// One line of the catalog: a descriptor, what the module needs to run, and how to build it.
struct ModuleEntry: Identifiable {
    let descriptor: ModuleDescriptor
    /// Checked at launch and again by `ModuleRegistry.refreshAvailability()`. `nil`: can run.
    let requirement: @MainActor () -> UnmetRequirement?
    let availability: ModuleAvailability
    /// The keys of the module's menu. The shortcut field refuses them, even while the module is off.
    let menuKeys: Set<MenuKey>

    var id: String { descriptor.id }

    /// How to create the module, or `nil` for a planned one.
    var make: ((ModuleContext) -> any NiftoModule)? {
        guard case .built(let make) = availability else { return nil }
        return make
    }

    /// A built module.
    init(
        descriptor: ModuleDescriptor,
        requirement: @escaping @MainActor () -> UnmetRequirement? = { nil },
        menuKeys: Set<MenuKey> = [],
        make: @escaping (ModuleContext) -> any NiftoModule
    ) {
        self.descriptor = descriptor
        self.requirement = requirement
        self.availability = .built(make: make)
        self.menuKeys = menuKeys
    }

    private init(planned descriptor: ModuleDescriptor, expected: PlannedRelease) {
        self.descriptor = descriptor
        self.requirement = { nil }
        self.availability = .planned(expected)
        self.menuKeys = []
    }

    /// A module announced in the catalog but not built yet: nothing to create.
    static func planned(_ descriptor: ModuleDescriptor, expected: PlannedRelease) -> Self {
        Self(planned: descriptor, expected: expected)
    }
}

/// Every module Nifto knows about, in display order.
/// Adding a module means adding one line here and its own folder; nothing else changes.
enum ModuleCatalog {
    static let all: [ModuleEntry] = [
        ModuleEntry(
            descriptor: HomebrewModule.descriptor,
            requirement: HomebrewModule.requirement,
            make: { _ in HomebrewModule() }
        ),
        .planned(
            ModuleDescriptor(
                id: "window-layout",
                name: "Window layout",
                summary: "Snap windows to halves, thirds and quarters",
                symbol: "rectangle.split.2x1",
                permissions: [.accessibility],
                enabledByDefault: false
            ),
            expected: .soon
        ),
        .planned(
            ModuleDescriptor(
                id: "screenshot",
                name: "Screenshot",
                summary: "Capture an area, a window or a screen",
                symbol: "camera.viewfinder",
                permissions: [.screenRecording],
                enabledByDefault: false
            ),
            expected: .soon
        ),
        .planned(
            ModuleDescriptor(
                id: "notch-island",
                name: "Notch island",
                summary: "A compact panel around the notch",
                symbol: "capsule.portrait",
                permissions: [],
                enabledByDefault: false
            ),
            expected: .soon
        ),
        .planned(
            ModuleDescriptor(
                id: "app-volume",
                name: "Per-app volume",
                summary: "Set the volume of each app",
                symbol: "speaker.wave.2",
                permissions: [.audioCapture],
                enabledByDefault: false
            ),
            expected: .soon
        ),
        .planned(
            ModuleDescriptor(
                id: "dock",
                name: "Dock & windows",
                summary: "Window previews and actions from the Dock",
                symbol: "dock.rectangle",
                permissions: [.accessibility, .screenRecording],
                enabledByDefault: false
            ),
            expected: .later
        ),
    ]
}
