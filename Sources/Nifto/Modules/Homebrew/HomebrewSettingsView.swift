// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Homebrew page of the Settings window.
struct HomebrewSettingsView: View {
    @Bindable var model: HomebrewModule

    var body: some View {
        Form {
            Section {
                LabeledContent("Location") {
                    Text(verbatim: model.client.executable.path)
                        .textSelection(.enabled)
                }
                LabeledContent("Version") {
                    Text(verbatim: model.brewVersion ?? "—")
                }
            }

            Section("Maintenance") {
                Toggle("Also delete all downloaded files in the cache", isOn: $model.pruneAllCache)
            }
        }
        .formStyle(.grouped)
    }
}
