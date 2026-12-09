// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The Homebrew screen: one scrolling page with Homebrew's state, the packages, maintenance
/// and the health check, so nothing hides behind a sidebar entry. Search sits in the toolbar
/// (HIG: a search field in the toolbar searches the window's content); the command output
/// stays at the bottom, out of the way.
struct HomebrewView: View {
    let model: HomebrewModule

    @AppStorage("homebrew.showsOutput") private var showsOutput = true
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let message = model.errorMessage {
                ErrorBanner(message: message, onDismiss: model.dismissError)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HomebrewStatusHeader(model: model)
                    HomebrewPackagesSection(model: model, query: query)
                    HomebrewMaintenanceSection(model: model)
                    HomebrewHealthSection(model: model)
                }
                .padding(24)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity)
            }

            if showsOutput {
                Divider()
                CommandOutputView(model: model)
                    .frame(height: 150)
            }
        }
        .navigationTitle(Text(verbatim: "Homebrew"))
        .searchable(text: $query, placement: .toolbar, prompt: Text("Search for a package"))
        .searchFocused($searchFocused)
        // Searching brew takes a moment: wait until typing pauses, and restart on each change.
        .task(id: query) {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            model.search(query)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: $showsOutput) {
                    Label("Output", systemImage: "terminal")
                }
                .help(Text("Show or hide the command output"))
            }
        }
        .background {
            // ⌘F puts the cursor in the search field, as in Finder or Mail.
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }
}

/// Homebrew's version, the number of packages, when the catalogue was last updated, and the
/// one button that updates it all.
private struct HomebrewStatusHeader: View {
    let model: HomebrewModule

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "mug")
                .font(.title)
                .foregroundStyle(.secondary)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.title2.weight(.semibold))
                Group {
                    if model.isUpdatingHomebrew {
                        Text("Updating Homebrew…")
                    } else if let date = model.lastUpdate {
                        Text("Up to date as of \(date, style: .relative) ago")
                    } else {
                        Text("Never updated")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: model.updateHomebrew) {
                HStack(spacing: 6) {
                    if model.isUpdatingHomebrew {
                        ProgressView().controlSize(.small)
                    }
                    Text("Update Homebrew")
                }
            }
            .disabled(model.isBusy)
            .help(Text("Updates Homebrew and its list of available versions, then looks for package updates"))
        }
    }

    private var title: Text {
        let count = Text("^[\(model.installed.count) package](inflect: true)")
        guard let version = model.brewVersion else { return count }
        return Text("Homebrew \(version) · \(count)")
    }
}

/// A titled block of the page, like a group in System Settings.
struct HomebrewSection<Content: View, Accessory: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                accessory
            }
            content
        }
    }
}

extension HomebrewSection where Accessory == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = EmptyView()
        self.content = content()
    }
}

extension HomebrewSection {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }
}

private struct CommandOutputView: View {
    let model: HomebrewModule

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let command = model.runningCommand {
                    ProgressView().controlSize(.mini)
                    Text(verbatim: command)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                } else {
                    Text("Output")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.output.text, forType: .string)
                }
                .controlSize(.small)
                .disabled(model.output.isEmpty)
                Button("Clear", action: model.clearOutput)
                    .controlSize(.small)
                    .disabled(model.output.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            ScrollViewReader { proxy in
                ScrollView {
                    // Lazy: only the visible lines are laid out, however long the log gets.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.output.displayLines) { line in
                            Text(verbatim: line.text.isEmpty ? " " : line.text)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .id(line.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                .onChange(of: model.output.lastID) { _, lastID in
                    if let lastID { proxy.scrollTo(lastID, anchor: .bottom) }
                }
            }
        }
        .background(.background.secondary)
    }
}

private struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(verbatim: message)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(10)
        .background(.orange.opacity(0.12))
    }
}
