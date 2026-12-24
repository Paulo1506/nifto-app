// SPDX-License-Identifier: GPL-3.0-or-later

import Observation
import SwiftUI
import os

/// The page shown in the main window, and the way to bring that window forward on a page.
@Observable
final class AppNavigation {
    /// The module page shown in the main window; `nil` before the window first shows one, and
    /// when no module runs.
    var selectedModuleID: String?

    /// Ignored by observation: no view redraws when it is attached.
    @ObservationIgnored private var openWindow: OpenWindowAction?
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "app")

    /// Selects a module's page when the module is running; otherwise nothing changes.
    func select(moduleID: String, in registry: ModuleRegistry) {
        guard registry.module(moduleID) != nil else { return }
        selectedModuleID = moduleID
    }

    /// Selects the first running module when none is selected, or when the selected one was
    /// turned off: the window never stays on a page that is gone.
    func selectRunningModule(in registry: ModuleRegistry) {
        guard selectedModuleID.flatMap(registry.module) == nil else { return }
        selectedModuleID = registry.enabledModules.first?.descriptor.id
    }

    /// For views: selects the page and brings the main window forward.
    func showModule(id: String, registry: ModuleRegistry, openWindow: OpenWindowAction) {
        select(moduleID: id, in: registry)
        AppActivation.open(WindowID.main, with: openWindow)
    }

    /// For a module object, which has no view environment: selects its own page and brings the
    /// main window forward with the attached action.
    func showOwnPage(of module: any NiftoModule) {
        selectedModuleID = module.descriptor.id
        guard let openWindow else {
            Self.logger.error("No openWindow action attached: the main window was not opened")
            return
        }
        AppActivation.open(WindowID.main, with: openWindow)
    }

    /// Called by the menu bar label, which appears at launch.
    func attach(openWindow: OpenWindowAction) {
        self.openWindow = openWindow
    }
}

/// Hands the `openWindow` action of the view it modifies to `AppNavigation`.
struct OpenWindowAttachment: ViewModifier {
    let navigation: AppNavigation
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { navigation.attach(openWindow: openWindow) }
    }
}
