// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The end of a module row: the on/off switch, a "Soon" / "Later" badge for a planned module, or,
/// when the module cannot run on this Mac, a link that fixes it ("Get Homebrew").
struct ModuleSwitch: View {
    let entry: ModuleEntry
    var controlSize: ControlSize = .regular
    @Environment(ModuleRegistry.self) private var registry

    private var descriptor: ModuleDescriptor { entry.descriptor }

    var body: some View {
        switch entry.availability {
        case .planned(let expected):
            PlannedBadge(expected: expected)
        case .built:
            if let unmet = registry.unmetRequirement(descriptor.id) {
                if let url = unmet.url {
                    Link(destination: url) { Text(unmet.actionTitle) }
                        .font(.caption)
                } else {
                    Text("Unavailable").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Toggle(
                    isOn: Binding(
                        get: { registry.isEnabled(descriptor.id) },
                        set: { registry.setEnabled(descriptor.id, $0) }
                    )
                ) {
                    Text(descriptor.name)
                }
                .toggleStyle(.switch)
                .controlSize(controlSize)
                .labelsHidden()
            }
        }
    }
}

/// Why a module is unavailable ("Homebrew is not installed"), under its name; nothing otherwise.
struct UnmetRequirementText: View {
    let moduleID: String
    @Environment(ModuleRegistry.self) private var registry

    var body: some View {
        if let unmet = registry.unmetRequirement(moduleID) {
            Text(unmet.message).font(.caption).foregroundStyle(.orange)
        }
    }
}
