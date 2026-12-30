// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct WindowLayoutSettingsView: View {
    @Bindable var settings: WindowLayoutSettings

    var body: some View {
        Form {
            Section {
                LabeledContent("Margin around windows") {
                    HStack {
                        TextField(value: $settings.margin, format: .number) { Text("Margin around windows") }
                            .labelsHidden()
                        Stepper(
                            "Margin around windows", value: $settings.margin, in: WindowLayoutSettings.marginRange
                        )
                        .labelsHidden()
                        Text("pt", comment: "Unit after the margin field: points")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
