// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Settings window, laid out like System Settings: a sidebar with the general pages,
/// then one page per module that is on and has settings.
struct SettingsView: View {
    @Environment(ModuleRegistry.self) private var registry

    enum Page: Hashable {
        case general, modules, permissions
        case module(String)
    }

    @State private var page: Page? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section {
                    Label("General", systemImage: "gearshape").tag(Page.general)
                    Label("Modules", systemImage: "square.stack.3d.up").tag(Page.modules)
                    Label("Permissions", systemImage: "hand.raised").tag(Page.permissions)
                }
                let configurable = registry.enabledModules.filter { $0.makeSettingsView() != nil }
                if !configurable.isEmpty {
                    Section("Modules") {
                        ForEach(configurable, id: \.descriptor.id) { module in
                            Label {
                                Text(module.descriptor.name)
                            } icon: {
                                Image(systemName: module.descriptor.symbol)
                            }
                            .tag(Page.module(module.descriptor.id))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(title)
                // Like System Settings: the form scrolls under a title bar with no
                // separator line of its own.
                .toolbarBackground(.hidden, for: .windowToolbar)
        }
        .frame(minWidth: 680, minHeight: 460)
    }

    @ViewBuilder
    private var detail: some View {
        switch page ?? .general {
        case .general:
            GeneralSettingsView()
        case .modules:
            ModulesSettingsView()
        case .permissions:
            PermissionsSettingsView()
        case .module(let id):
            if let view = registry.module(id)?.makeSettingsView() {
                view
            } else {
                GeneralSettingsView()
            }
        }
    }

    private var title: Text {
        switch page ?? .general {
        case .general: Text("General")
        case .modules: Text("Modules")
        case .permissions: Text("Permissions")
        case .module(let id):
            registry.module(id).map { Text($0.descriptor.name) } ?? Text(verbatim: "")
        }
    }
}

private struct GeneralSettingsView: View {
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var needsApproval = LaunchAtLogin.needsApproval
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Startup") {
                // A binding rather than `onChange`: the switch only moves once macOS accepted
                // the change, so a failure never triggers a second, opposite call.
                // A closure, not the method itself (`set: setLaunchAtLogin`): converting the method
                // crashes the Swift 6.3 compiler (Xcode 26), which CI uses.
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                if let launchError {
                    Text(verbatim: launchError).font(.caption).foregroundStyle(.red)
                } else if needsApproval {
                    HStack {
                        Text("macOS needs your approval to open Nifto at login.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open System Settings…") { LaunchAtLogin.openSystemSettings() }
                    }
                }
            }

            Section {
                LabeledContent("Language") {
                    Button("Change in System Settings…") {
                        NSWorkspace.shared.open(AppInfo.languageSettingsURL)
                    }
                }
            } footer: {
                // The trailing `\` joins the lines: the localization key stays one sentence.
                Text(
                    """
                    Nifto follows the language of macOS. You can choose another language for Nifto only \
                    in System Settings › General › Language & Region › Applications.
                    """
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("About") {
                LabeledContent("Version") { Text(verbatim: AppInfo.version) }
                LabeledContent("License") { Text(verbatim: "GPL-3.0-or-later") }
                LabeledContent("Source code") {
                    Link(destination: AppInfo.repositoryURL) {
                        Text(verbatim: "GitHub")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            launchError = nil
        } catch {
            launchError = error.localizedDescription
        }
        launchAtLogin = LaunchAtLogin.isEnabled
        needsApproval = LaunchAtLogin.needsApproval
    }
}

private struct ModulesSettingsView: View {
    @Environment(ModuleRegistry.self) private var registry

    var body: some View {
        Form {
            Section {
                ForEach(registry.entries) { entry in
                    let descriptor = entry.descriptor
                    HStack(spacing: 12) {
                        Image(systemName: descriptor.symbol)
                            .font(.title3)
                            .frame(width: 26)
                            .foregroundStyle(registry.canBeTurnedOn(entry.id) ? .primary : .tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(descriptor.name)
                            Text(descriptor.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            UnmetRequirementText(moduleID: descriptor.id)
                        }
                        Spacer()
                        ModuleSwitch(entry: entry)
                    }
                }
            } footer: {
                Text("A module that is off loads nothing and asks for no permission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { registry.refreshAvailability() }
    }
}

private struct PermissionsSettingsView: View {
    @Environment(PermissionManager.self) private var permissions

    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases) { permission in
                    PermissionRow(permission: permission)
                        .padding(.vertical, 2)
                }
            } footer: {
                Text("Nifto asks for a permission only when you turn on a module that needs it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await permissions.watch() }
    }
}
