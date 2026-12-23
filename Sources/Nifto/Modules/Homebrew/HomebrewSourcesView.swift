// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import SwiftUI

/// The details of the Sources line: the sources added to Homebrew, or why they do not show.
/// homebrew/core and homebrew/cask are there only when they were added too: by default brew reads them
/// without adding them.
struct HomebrewSourcesView: View {
    let model: HomebrewModule
    /// Selects this package in the list.
    let showPackage: (HomebrewRow.ID) -> Void

    // Here, not in the table: they stay while an error takes its place.
    @State private var selection: Set<SourceRow.ID> = []
    @State private var expanded: Set<SourceRow.ID> = []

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
        case .read(let sources):
            VStack(alignment: .leading, spacing: 12) {
                ForEach(SourceRows.notes(sources), id: \.self) { SourcesNote(note: $0) }
                    .padding(.horizontal, 20)
                table(sources)
            }
        }
    }

    private func table(_ sources: TapsStore.Sources) -> some View {
        let installed = model.installed.map { SourceRows.id(ofPackage: $0.name, isCask: $0.kind == .cask) }
        let rows = SourceRows.rows(
            sources, installed: Set(installed), hidden: SourceRows.hiddenNames(model.hidden))
        return HomebrewSourcesTable(
            model: model, rows: rows, showsTrust: sources.trust != nil, selection: $selection, expanded: $expanded,
            showPackage: showPackage
        )
        // A source removed in Terminal takes its selection with it.
        .onChange(of: rows.flatMap { [$0.id] + ($0.children ?? []).map(\.id) }, initial: true) { _, ids in
            selection.formIntersection(ids)
            expanded.formIntersection(ids)
        }
    }
}

/// A sentence above the table.
private struct SourcesNote: View {
    let note: SourceRows.Note

    var body: some View {
        switch note {
        case .notRequired: sentence("Homebrew does not require trusted sources on this Mac.")
        case .notAvailable: sentence("This version of Homebrew has no trust list.")
        case .twoLists:
            VStack(alignment: .leading, spacing: 4) {
                sentence("There are two Homebrew trust lists on this Mac. Nifto uses the one in ~/.homebrew.")
                Button("Show in Finder") {
                    let list = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".homebrew/trust.json")
                    NSWorkspace.shared.activateFileViewerSelecting([list])
                }
                .buttonStyle(.link)
            }
        case .onlyOfficial: sentence("Add a source to install packages from outside Homebrew.")
        }
    }

    private func sentence(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
