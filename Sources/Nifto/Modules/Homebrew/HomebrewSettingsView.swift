// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

struct HomebrewSettingsView: View {
    let model: HomebrewModule
    @Environment(\.appearsActive) private var appearsActive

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

            UpdatesSection(isBlocked: model.isCheckBlockedByBrew)
            AnalyticsSection(model: model)
        }
        .formStyle(.grouped)
        .onAppear {
            model.loadAnalytics()
            model.readBrewSettings()
        }
        .onChange(of: appearsActive) { _, active in
            if active { model.readBrewSettings() }
        }
    }
}

private struct UpdatesSection: View {
    let isBlocked: Bool
    @AppStorage(AutomaticCheckRecord.isEnabledKey) private var isOn = false

    var body: some View {
        Section {
            Toggle("Check automatically", isOn: isBlocked ? .constant(false) : $isOn)
                .disabled(isBlocked)
        } header: {
            Text("Updates")
        } footer: {
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var explanation: LocalizedStringKey {
        if isBlocked {
            "Kept off by the HOMEBREW_NO_AUTO_UPDATE variable, for example in a brew.env file."
        } else {
            """
            Once a day, Nifto updates Homebrew's list of packages to count the updates available. \
            It never updates your packages.
            """
        }
    }
}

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

    /// The most specific reason first.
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
