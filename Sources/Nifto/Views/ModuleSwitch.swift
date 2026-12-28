// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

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

struct UnmetRequirementText: View {
    let moduleID: String
    @Environment(ModuleRegistry.self) private var registry

    var body: some View {
        if let unmet = registry.unmetRequirement(moduleID) {
            Text(unmet.message).font(.caption).foregroundStyle(.orange)
        }
    }
}
