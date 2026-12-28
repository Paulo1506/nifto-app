// SPDX-License-Identifier: GPL-3.0-or-later

import Observation
import SwiftUI
import os

@Observable
final class AppNavigation {
    var selectedModuleID: String?

    @ObservationIgnored private var openWindow: OpenWindowAction?
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "app")

    func select(moduleID: String, in registry: ModuleRegistry) {
        guard registry.module(moduleID) != nil else { return }
        selectedModuleID = moduleID
    }

    func selectRunningModule(in registry: ModuleRegistry) {
        guard selectedModuleID.flatMap(registry.module) == nil else { return }
        selectedModuleID = registry.enabledModules.first?.descriptor.id
    }

    func showModule(id: String, registry: ModuleRegistry, openWindow: OpenWindowAction) {
        select(moduleID: id, in: registry)
        AppActivation.open(WindowID.main, with: openWindow)
    }

    /// For a module object, which has no view environment.
    func showOwnPage(of module: any NiftoModule) {
        selectedModuleID = module.descriptor.id
        guard let openWindow else {
            Self.logger.error("No openWindow action attached: the main window was not opened")
            return
        }
        AppActivation.open(WindowID.main, with: openWindow)
    }

    func attach(openWindow: OpenWindowAction) {
        self.openWindow = openWindow
    }
}

struct OpenWindowAttachment: ViewModifier {
    let navigation: AppNavigation
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { navigation.attach(openWindow: openWindow) }
    }
}
