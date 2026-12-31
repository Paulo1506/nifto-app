// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

struct ModuleContext {
    let navigation: AppNavigation
    let hotKeys: HotKeyCenter
    let keyNames: KeyNames
    let permissions: PermissionManager
    let storage: ModuleStorage
}

enum ModuleAvailability {
    case built(make: (ModuleContext) -> any NiftoModule)
    case planned(PlannedRelease)
}

/// No version number: it is chosen only when a release is published, and the plan can change until then.
enum PlannedRelease {
    case soon
    case later

    var label: LocalizedStringResource {
        switch self {
        case .soon: "Soon"
        case .later: "Later"
        }
    }

    var help: LocalizedStringResource {
        switch self {
        case .soon: "Planned for an upcoming version"
        case .later: "Planned, no date yet"
        }
    }
}

struct UnmetRequirement: Equatable {
    let message: LocalizedStringResource
    let actionTitle: LocalizedStringResource
    let url: URL?
}

struct ModuleDescriptor: Identifiable {
    let id: String
    let name: LocalizedStringResource
    let summary: LocalizedStringResource
    let symbol: String
    let permissions: [Permission]
    /// On at first launch? Yes only for a module that needs no permission, is useful to most
    /// people and does no unrequested background or network work. Every module states it.
    let enabledByDefault: Bool
}

struct QuitQuestion {
    let title: String
    let message: String
}

protocol NiftoModule: AnyObject {
    var descriptor: ModuleDescriptor { get }
    func start()
    func stop()
    /// One screen per module: the sidebar lists modules, never their parts.
    func makeMainView() -> AnyView
    func makeSettingsView() -> AnyView?
    var statusBadge: String? { get }
    var sidebarBadge: Int { get }
    var quitQuestion: QuitQuestion? { get }
    /// Returns once the work has really ended.
    func stopForQuit() async
}

extension NiftoModule {
    var statusBadge: String? { nil }
    var sidebarBadge: Int { 0 }
    var quitQuestion: QuitQuestion? { nil }
    func stopForQuit() async { stop() }
}

struct ModuleEntry: Identifiable {
    let descriptor: ModuleDescriptor
    let requirement: @MainActor () -> UnmetRequirement?
    let availability: ModuleAvailability
    /// Refused as shortcuts, even while the module is off.
    let menuKeys: Set<MenuKey>

    var id: String { descriptor.id }

    var make: ((ModuleContext) -> any NiftoModule)? {
        guard case .built(let make) = availability else { return nil }
        return make
    }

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

    static func planned(_ descriptor: ModuleDescriptor, expected: PlannedRelease) -> Self {
        Self(planned: descriptor, expected: expected)
    }
}

/// In display order.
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
