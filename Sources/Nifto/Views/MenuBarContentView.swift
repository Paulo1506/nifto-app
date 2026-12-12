// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The small panel that opens from the menu bar icon.
struct MenuBarContentView: View {
    @Environment(ModuleRegistry.self) private var registry
    @Environment(PermissionManager.self) private var permissions
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                NiftoMark(size: 20)
                Text("Nifto").font(.headline)
                Spacer()
                Text(verbatim: AppInfo.version)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            SectionTitle("Modules")
            ForEach(registry.entries) { entry in
                ModuleMenuRow(entry: entry)
            }

            Divider()

            SectionTitle("Permissions")
            ForEach(Permission.allCases) { permission in
                PermissionRow(permission: permission, compact: true)
            }

            Divider()

            VStack(spacing: 2) {
                MenuActionButton(title: "Open Nifto", symbol: "macwindow") {
                    dismiss()
                    AppActivation.open(WindowID.main, with: openWindow)
                }
                MenuActionButton(title: "Settings…", symbol: "gearshape") {
                    dismiss()
                    AppActivation.open(WindowID.settings, with: openWindow)
                }
                MenuActionButton(title: "Quit Nifto", symbol: "power") {
                    // Closed first: the panel floats above windows, and stayed over the question
                    // Nifto may ask before quitting.
                    dismiss()
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(12)
        .frame(width: 330)
        .task { await permissions.watch() }
        .onAppear { registry.refreshAvailability() }
    }
}

private struct SectionTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }
}

private struct ModuleMenuRow: View {
    let entry: ModuleEntry
    @Environment(ModuleRegistry.self) private var registry

    var body: some View {
        let descriptor = entry.descriptor
        let isDimmed = !registry.canBeTurnedOn(entry.id)

        HStack(spacing: 10) {
            Image(systemName: descriptor.symbol)
                .frame(width: 20)
                .foregroundStyle(isDimmed ? .tertiary : .primary)

            VStack(alignment: .leading, spacing: 1) {
                Text(descriptor.name)
                    .foregroundStyle(isDimmed ? .secondary : .primary)
                if let badge {
                    Text(badge).font(.caption).foregroundStyle(.orange)
                }
                UnmetRequirementText(moduleID: descriptor.id)
            }

            Spacer()

            ModuleSwitch(entry: entry, controlSize: .mini)
        }
    }

    /// Short live status from the module, whatever the module is.
    private var badge: String? {
        registry.module(entry.id)?.statusBadge
    }
}

/// "Soon" / "Later" capsule for modules that are not built yet.
struct PlannedBadge: View {
    let expected: PlannedRelease

    var body: some View {
        Text(expected.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
            .foregroundStyle(.secondary)
            .help(Text(expected.help))
    }
}

private struct MenuActionButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
