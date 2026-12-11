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

            AnalyticsSection(model: model)

            Section("Maintenance") {
                Toggle("Also delete all downloaded files in the cache", isOn: $model.pruneAllCache)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.loadAnalytics() }
    }
}

/// Homebrew's anonymous analytics, read from brew and written with `brew analytics on|off`.
private struct AnalyticsSection: View {
    let model: HomebrewModule

    var body: some View {
        Section {
            if model.analytics == .notLoaded {
                // A switch would show Off while brew is asked.
                LabeledContent("Send anonymous statistics to Homebrew") {
                    ProgressView().controlSize(.small)
                }
            } else {
                // A binding rather than `onChange`: the switch shows what brew reports.
                Toggle(
                    "Send anonymous statistics to Homebrew",
                    isOn: Binding(get: { model.analytics == .loaded(.on) }, set: { model.setAnalytics($0) })
                )
                .disabled(!model.canChangeAnalytics)
            }
        } header: {
            Text("Privacy")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(explanation).foregroundStyle(.secondary)
                // Keeps the link colour, so it reads as a link.
                if let learnMore = URL(string: "https://docs.brew.sh/Analytics") {
                    Link("Learn more about Homebrew's analytics", destination: learnMore)
                }
            }
            .font(.caption)
        }
    }

    /// Why the switch is as it is, most specific reason first.
    private var explanation: LocalizedStringKey {
        if model.analytics == .loaded(.keptOffByVariable) {
            "Kept off by the HOMEBREW_NO_ANALYTICS variable, for example in a brew.env file."
        } else if model.analytics == .unreadable {
            "Nifto could not read this setting from Homebrew."
        } else if model.analyticsChangeFailed {
            "Homebrew did not change this setting."
        } else if model.session.isRunning {
            "Available when the running Homebrew command ends."
        } else {
            "This is Homebrew's own setting: it also applies to brew in Terminal."
        }
    }
}
