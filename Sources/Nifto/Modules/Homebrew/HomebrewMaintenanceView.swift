// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Maintenance: one analysis, one "Clean Up…" that removes old versions, the cache and the
/// unused dependencies together, after a confirmation that lists them.
struct HomebrewMaintenanceSection: View {
    let model: HomebrewModule

    @State private var confirmsCleanup = false

    private var unused: [String] { model.autoremovePreview ?? [] }
    private var hasWork: Bool { !(model.cleanupPreview?.items.isEmpty ?? true) || !unused.isEmpty }

    var body: some View {
        HomebrewSection("Maintenance") {
            HStack(alignment: .center, spacing: 12) {
                summary
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Analyze", action: model.previewCleanup)
                Button("Clean Up…") { confirmsCleanup = true }
                    .disabled(!hasWork)
            }
            .disabled(model.isBusy)
            .homebrewBox()
        }
        .sheet(isPresented: $confirmsCleanup) {
            if let preview = model.cleanupPreview {
                CleanupConfirmation(model: model, preview: preview, unused: unused) {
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
            if hasWork {
                Text(verbatim: summaryText(preview))
            } else {
                Text("Nothing to clean up.").foregroundStyle(.secondary)
            }
        } else {
            Text("Old versions, cache and unused dependencies.").foregroundStyle(.secondary)
        }
    }

    /// One whole sentence per case, so each language writes it its own way.
    private func summaryText(_ preview: BrewCleanupPreview) -> String {
        let count = unused.count
        return switch (preview.freedSpace, unused.isEmpty) {
        case (let freed?, true):
            String(localized: "About \(freed) can be freed.")
        case (let freed?, false):
            String(inflecting: "About \(freed) can be freed · ^[\(count) unused dependency](inflect: true).")
        case (nil, false):
            String(inflecting: "^[\(count) unused dependency](inflect: true).")
        case (nil, true):
            // brew prints no total when what it would remove adds up to zero bytes.
            String(localized: "Old versions and the cache can be deleted.")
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
