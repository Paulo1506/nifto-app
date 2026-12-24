// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The Homebrew screen: the list on the leading side, the details of what it selects on the
/// trailing side. HIG › Sidebars: "consider using a split view interface that includes a content
/// list between the sidebar items and detail view". The Homebrew line above the list shows
/// Homebrew's state, maintenance and health; it is selected at launch, so the details are never
/// blank and never open or close. Search sits in the toolbar (HIG: a search field in the toolbar
/// searches the window's content); the command output stays under the details, out of the way.
struct HomebrewView: View {
    let model: HomebrewModule

    @AppStorage("homebrew.showsOutput") private var showsOutput = true
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var filter: HomebrewFilter = .all
    @State private var selection: Set<HomebrewItem> = [.overview]
    /// The window is in front: coming back to it reads the services and the sources again (a service
    /// may have stopped or crashed outside Nifto, a source been added or removed in Terminal).
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        VStack(spacing: 0) {
            if let message = model.session.errorMessage {
                ErrorBanner(message: message, onDismiss: model.session.dismissError)
            }

            HStack(spacing: 0) {
                // A set width: with an HSplitView the window could not be made narrower than
                // 1001 pt, wider than its 960 pt default.
                HomebrewPackageColumn(
                    model: model, query: $query, filter: $filter, selection: $selection
                )
                .frame(width: 280)
                Divider()

                VStack(spacing: 0) {
                    HomebrewDetailColumn(model: model, selection: $selection) { shown in
                        // A search that hides them would send the list back to All.
                        query = ""
                        filter = .services
                        let ids = model.packageIDs(of: shown)
                        selection = ids.isEmpty ? [.overview] : Set(ids.map(HomebrewItem.package))
                    }
                    .frame(maxHeight: .infinity)
                    if showsOutput {
                        Divider()
                        BrewOutputPanel(session: model.session)
                            .frame(height: 150)
                    }
                }
                // The window cannot squeeze the details: their labels, values and buttons need
                // this much. Hiding the modules sidebar still makes the window narrower.
                .frame(minWidth: 420, maxWidth: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: "Homebrew"))
        .searchable(text: $query, placement: .toolbar, prompt: Text("Search for a package"))
        .searchFocused($searchFocused)
        // Another module or a closed window: no field shows the search, no command reruns it.
        .onDisappear { model.clearSearch() }
        .onChange(of: appearsActive) { _, active in
            guard active else { return }
            model.readServices()
            if model.taps.wasRead { model.readSources() }
        }
        // Searching brew takes a moment: wait until typing pauses, and restart on each change.
        .task(id: query) {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                model.clearSearch()
                return
            }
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
        .sheet(item: Binding(get: { model.uninstallPlan }, set: { if $0 == nil { model.cancelUninstall() } })) {
            UninstallConfirmation(model: model, plan: $0)
        }
        // Here, not in the Sources view: it shows even when the user selected something else meanwhile.
        .sheet(item: Binding(get: { model.sourceRemoval }, set: { if $0 == nil { model.cancelRemoval() } })) {
            SourceRemovalConfirmation(model: model, removal: $0)
        }
        // File › Find a Package… (⌘F) puts the cursor in the search field; View › Show Output.
        .focusedSceneValue(\.packageSearchFocus, $searchFocused)
        .focusedSceneValue(\.showsCommandOutput, $showsOutput)
    }
}

/// A titled block of the overview, like a group in System Settings.
struct HomebrewSection<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
    }
}

extension View {
    /// The rounded box a section's content sits in.
    func homebrewBox() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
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
            .help(Text("Dismiss"))
        }
        .padding(10)
        .background(.orange.opacity(0.12))
        // The banner appears without moving the focus: VoiceOver says it, or the user would
        // not know the command failed. Coming back to the screen says it again, as the banner
        // shows again.
        .onAppear { announce() }
        .onChange(of: message) { announce() }
    }

    private func announce() {
        AccessibilityNotification.Announcement(message).post()
    }
}
