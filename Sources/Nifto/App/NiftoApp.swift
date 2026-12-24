// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@main
struct NiftoApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var permissions = PermissionManager()

    init() {
        AppActivation.startObserving()
    }

    var body: some Scene {
        // Scene titles are the app name (a proper noun, never translated).
        // The title bar shows the current page instead, through `navigationTitle`.
        Window(Text(verbatim: "Nifto"), id: WindowID.main) {
            MainWindowView()
                .environment(appDelegate.navigation)
                .environment(appDelegate.registry)
                .environment(permissions)
        }
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(replacing: .appSettings) {
                OpenSettingsCommand()
            }
            MainWindowCommands()
        }

        Window(Text(verbatim: "Nifto"), id: WindowID.settings) {
            SettingsView()
                .environment(appDelegate.registry)
                .environment(permissions)
        }
        .defaultSize(width: 720, height: 500)

        MenuBarExtra {
            MenuBarContentView()
                .environment(appDelegate.navigation)
                .environment(appDelegate.registry)
                .environment(permissions)
        } label: {
            NiftoMark()
                .modifier(OpenWindowAttachment(navigation: appDelegate.navigation))
        }
        .menuBarExtraStyle(.window)
    }
}

private struct OpenSettingsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            AppActivation.open(WindowID.settings, with: openWindow)
        }
        .keyboardShortcut(",")
    }
}
