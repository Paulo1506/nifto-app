// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// One permission: its state, which modules use it, and a way to fix it.
struct PermissionRow: View {
    let permission: Permission
    /// Compact layout for the menu bar panel.
    var compact = false

    @Environment(ModuleRegistry.self) private var registry
    @Environment(PermissionManager.self) private var permissions

    var body: some View {
        HStack(alignment: compact ? .center : .top, spacing: 10) {
            Image(systemName: permission.symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                if !compact {
                    Text(permission.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(usedByText)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            statusView
        }
    }

    @ViewBuilder
    private var statusView: some View {
        let needed = registry.isPermissionNeeded(permission)
        switch permissions.status(permission) {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .notGranted where needed:
            Button("Open Settings") { permissions.openSystemSettings(for: permission) }
                .controlSize(.small)
        case .notGranted, .unknown:
            Text(needed ? LocalizedStringKey("Asked on first use") : LocalizedStringKey("Not needed yet"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var usedByText: String {
        let names = registry.modules(requiring: permission).map { String(localized: $0.name) }
        let list = names.formatted(.list(type: .and))
        return String(localized: "Used by: \(list)")
    }
}
