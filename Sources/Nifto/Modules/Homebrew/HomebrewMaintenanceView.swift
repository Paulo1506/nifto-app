// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Maintenance: one analysis, one "Clean Up…" that removes old versions, the cache and the
/// unused dependencies together, after a confirmation that lists them.
struct HomebrewMaintenanceSection: View {
    let model: HomebrewModule

    @State private var confirmsCleanup = false

    private var unused: [String] { model.autoremovePreview ?? [] }

    var body: some View {
        HomebrewSection("Maintenance") {
            HStack(alignment: .center, spacing: 12) {
                summary
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Analyze", action: model.previewCleanup)
                Button("Clean Up…") { confirmsCleanup = true }
                    .disabled(!model.hasCleanupWork)
            }
            .disabled(model.isBusy)
            .homebrewBox()
        }
        .sheet(isPresented: $confirmsCleanup) {
            if let preview = model.cleanupPreview {
                CleanupConfirmation(
                    model: model, standard: preview, full: model.fullCleanupPreview, unused: unused
                ) {
                    confirmsCleanup = false
                }
            }
        }
        .onAppear {
            if model.cleanupPreview == nil { model.previewCleanup() }
        }
    }

    @ViewBuilder
    private var summary: some View {
        if let preview = model.cleanupPreview {
            let choice = CleanupChoice(
                standard: preview, full: model.fullCleanupPreview, unused: unused, pruneAll: false)
            if choice.summary == .nothing {
                Text("Nothing to clean up.").foregroundStyle(.secondary)
            } else {
                Text(verbatim: summaryText(choice.summary))
            }
        } else {
            Text("Old versions, cache and unused dependencies.").foregroundStyle(.secondary)
        }
    }

    /// One whole sentence per case, so each language writes it its own way.
    private func summaryText(_ summary: CleanupChoice.Summary) -> String {
        switch summary {
        case .freed(let freed, unused: 0):
            String(localized: "About \(freed) can be freed.")
        case .freed(let freed, let count):
            String(inflecting: "About \(freed) can be freed · ^[\(count) unused dependency](inflect: true).")
        case .unusedOnly(let count):
            String(inflecting: "^[\(count) unused dependency](inflect: true).")
        case .noTotal:
            // brew prints no total when what it would remove adds up to zero bytes.
            String(localized: "Old versions and the cache can be deleted.")
        case .downloads(let freed?):
            // Only downloaded files, which go only when the user ticks the box.
            String(localized: "The cache holds about \(freed) of downloaded files.")
        case .downloads(nil):
            String(localized: "The cache holds downloaded files.")
        case .nothing:
            String(localized: "Nothing to clean up.")
        }
    }
}

/// `brew doctor`: the result in a sentence, the details in the output.
struct HomebrewHealthSection: View {
    let model: HomebrewModule

    var body: some View {
        HomebrewSection("Health") {
            HStack(spacing: 12) {
                Group {
                    switch model.doctorResult {
                    case .healthy:
                        Label("No problem found.", systemImage: "checkmark.circle")
                    case .foundPossibleProblems:
                        Label(
                            "Possible problems found. Details are in the output below.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .foregroundStyle(.orange)
                    case nil:
                        Text("Looks for problems in the Homebrew setup (brew doctor).")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(model.doctorResult == nil ? "Run Diagnosis" : "Run Again") { model.doctor() }
                    .disabled(model.isBusy)
            }
            .homebrewBox()
        }
    }
}
