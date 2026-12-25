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
                    .fixedSize(horizontal: false, vertical: true)
                if isStatusUnderTitle { statusView }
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

            if !isStatusUnderTitle { statusView }
        }
    }

    private var display: PermissionDisplay {
        PermissionDisplay(
            permission, status: permissions.status(permission), isNeeded: registry.isPermissionNeeded(permission))
    }

    /// The panel is too narrow for the title of the system sounds, their state and the button on one line.
    private var isStatusUnderTitle: Bool {
        guard compact else { return false }
        return switch display {
        case .notVerified, .notGranted: true
        case .granted, .openSettings, .askedOnFirstUse, .notNeeded: false
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch display {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .openSettings:
            openSettingsButton
        case .askedOnFirstUse:
            secondaryText("Asked on first use")
        case .notNeeded:
            secondaryText("Not needed yet")
        case .notVerified:
            secondaryText("Not verified yet")
        case .notGranted(let opensSettings):
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { notGrantedParts(opensSettings: opensSettings) }
                VStack(alignment: compact ? .leading : .trailing, spacing: 4) {
                    notGrantedParts(opensSettings: opensSettings)
                }
            }
        }
    }

    @ViewBuilder
    private func notGrantedParts(opensSettings: Bool) -> some View {
        secondaryText("Not granted")
        if opensSettings { openSettingsButton }
    }

    private var openSettingsButton: some View {
        Button("Open Settings") { permissions.openSystemSettings(for: permission) }
            .controlSize(.small)
    }

    private func secondaryText(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var usedByText: String {
        let names = registry.modules(requiring: permission).map { String(localized: $0.name) }
        let list = names.formatted(.list(type: .and))
        return String(localized: "Used by: \(list)")
    }
}
