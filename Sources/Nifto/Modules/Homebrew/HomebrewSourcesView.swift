// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The details of the Sources line: the sources added to Homebrew, or why they do not show.
/// homebrew/core and homebrew/cask are there only when they were added too: by default brew reads them
/// without adding them.
struct HomebrewSourcesView: View {
    let model: HomebrewModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Sources").font(.headline)
                // The first read has its own, in place of the content.
                if model.taps.isReading, showsAnAnswer {
                    ProgressView().controlSize(.small)
                }
            }
            .padding([.horizontal, .top], 20)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var showsAnAnswer: Bool {
        if case .notRead = model.taps.content { false } else { true }
    }

    @ViewBuilder
    private var content: some View {
        switch model.taps.content {
        case .notRead:
            ProgressView("Loading…")
        case .unreadable(let reason):
            ContentUnavailableView {
                Label("Nifto could not read the sources from Homebrew.", systemImage: "exclamationmark.triangle")
            } description: {
                if !reason.isEmpty { Text(verbatim: reason) }
            } actions: {
                Button("Try Again", action: model.readSources)
                    .disabled(model.taps.isReading)
            }
        case .read(let sources) where sources.taps.isEmpty:
            Text("Add a source to install packages from outside Homebrew.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(20)
        case .read(let sources):
            List(sources.taps, id: \.id) { Text(verbatim: $0.name) }
                .listStyle(.inset)
        }
    }
}
