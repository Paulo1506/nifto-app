// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The main window: the sidebar lists the modules that are on, the detail shows the
/// selected module's screen.
///
/// Navigation lives in the sidebar (HIG: sidebars are for navigation), one row per module,
/// so the list stays short as modules are added. The toolbar holds only actions.
struct MainWindowView: View {
    @Environment(ModuleRegistry.self) private var registry
    @Environment(\.openWindow) private var openWindow
    @State private var selection: String?

    var body: some View {
        let modules = registry.enabledModules

        NavigationSplitView {
            List(selection: $selection) {
                ForEach(modules, id: \.descriptor.id) { module in
                    Label {
                        Text(module.descriptor.name)
                    } icon: {
                        Image(systemName: module.descriptor.symbol)
                    }
                    .badge(module.sidebarBadge)
                    .tag(module.descriptor.id)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            if let id = selection ?? modules.first?.descriptor.id, let module = registry.module(id) {
                module.makeMainView()
                    .id(id)
            } else {
                ContentUnavailableView {
                    Label("No module turned on", systemImage: "square.stack.3d.up.slash")
                } description: {
                    Text("Turn on a module in Settings.")
                } actions: {
                    Button("Open Settings") {
                        AppActivation.open(WindowID.settings, with: openWindow)
                    }
                }
            }
        }
        .onAppear {
            if selection == nil { selection = modules.first?.descriptor.id }
        }
    }
}
