// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The list: the Homebrew line, fixed on top, then the installed packages and what a search
/// found, each with its state. Select one or several lines (⌘-click, ⇧-click, as in Finder) to
/// see them in the details, where the actions are.
struct HomebrewPackageColumn: View {
    let model: HomebrewModule
    /// The toolbar's search. Cleared when it hides a package picked in the details.
    @Binding var query: String
    /// The list's filter: All or Updates.
    @Binding var filter: HomebrewFilter
    @Binding var selection: Set<HomebrewItem>

    /// A package picked in the details whose row is not in the list yet: brought into view once
    /// the list shows it.
    @State private var pendingScroll: HomebrewRow.ID?
    /// Selected packages the Updates filter keeps showing although they are no longer updates
    /// (pinned or upgraded from their details), until the selection, the filter or the search
    /// changes: their details stay in place instead of jumping to the Homebrew line.
    @State private var keptInView: Set<HomebrewRow.ID> = []
    @FocusState private var listFocused: Bool
    /// The Homebrew line has the keyboard: ↑ from the first package reaches it, ↓ goes back.
    @FocusState private var overviewFocused: Bool

    /// Arrows with these keep their own meaning; arrow keys always carry `.function` and
    /// `.numericPad`, which do not count.
    private static let movingModifiers: EventModifiers = [.shift, .command, .option, .control]

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let rows = model.rows(query: query, filter: filter, keeping: keptInView)
        let available = rows.filter { !$0.isInstalled }
        // The first line shown: installed packages come before those a search can install.
        let firstShown = (rows.first(where: \.isInstalled) ?? available.first)?.id

        VStack(spacing: 0) {
            // Outside the list, so it never scrolls away: it carries the running command and
            // Stop (HIG › Progress indicators: progress "in a consistent location").
            HomebrewOverviewRow(
                model: model, isSelected: selection.packageIDs.isEmpty, hasFocus: overviewFocused
            ) {
                selection = [.overview]
                overviewFocused = true
            }
            // Part of the list for the keyboard, though outside it: drawn as a selected row in
            // a focused list, without the focus ring the list does not draw either.
            .focusable()
            .focused($overviewFocused)
            .focusEffectDisabled()
            // Reached with Tab too: it takes the selection, as a row of a list does, so the
            // keyboard focus always shows.
            .onChange(of: overviewFocused) { _, focused in
                if focused { selection = [.overview] }
            }
            .onKeyPress(keys: [.downArrow]) { press in
                guard press.modifiers.isDisjoint(with: Self.movingModifiers),
                    let below = HomebrewItem.lineBelow(selection, firstShown: firstShown)
                else { return .ignored }
                selection = [below]
                listFocused = true
                return .handled
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            ScrollViewReader { proxy in
                List(selection: $selection) {
                    Section {
                        if rows.isEmpty {
                            emptyState
                                .frame(maxWidth: .infinity, minHeight: 60)
                        }
                        // A search shows the installed packages first, then those it can install.
                        ForEach(rows.filter(\.isInstalled)) { packageRow($0) }
                    } header: {
                        header(rows)
                    }

                    if !available.isEmpty {
                        Section("Available to Install") {
                            ForEach(available) { packageRow($0) }
                            if let more = model.moreResults(query: query) {
                                MoreResultsRow(more: more, isLoading: model.isSearching) {
                                    model.showMoreResults()
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                // A click selected a row without giving the list the keyboard focus, so the
                // arrow keys and Edit › Select All (⌘A) did nothing (seen with a bare SwiftUI List
                // too). A click in the list now focuses it.
                .focused($listFocused)
                .simultaneousGesture(TapGesture().onEnded { listFocused = true })
                // ↑ alone: with a modifier (⇧↑ extends the selection), the list keeps the key.
                .onKeyPress(keys: [.upArrow]) { press in
                    guard press.modifiers.isDisjoint(with: Self.movingModifiers),
                        let above = HomebrewItem.lineAbove(selection, firstShown: firstShown)
                    else { return .ignored }
                    selection = [above]
                    overviewFocused = true
                    return .handled
                }
                .contextMenu(forSelectionType: HomebrewItem.self) { items in
                    contextMenu(rows.filter { items.packageIDs.contains($0.id) })
                }
                .onChange(of: rows.map(\.id)) { _, ids in
                    if filter == .updates {
                        let kept = model.keptInView(selection.packageIDs, shown: Set(ids))
                        if !kept.isEmpty {
                            // The rows are built again with them on the next update.
                            keptInView.formUnion(kept)
                            return
                        }
                    }
                    selection = HomebrewItem.kept(selection, shown: ids)
                    if let id = pendingScroll, ids.contains(id) {
                        pendingScroll = nil
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: selection) { _, items in
                    keptInView.formIntersection(items.packageIDs)
                    follow(items, shown: rows.map(\.id), proxy: proxy)
                }
                .onChange(of: filter) { keptInView = [] }
                .onChange(of: query) { keptInView = [] }
            }
        }
    }

    /// Keeps the list in step with the selection. A package picked in the details may be hidden
    /// by the search or the filter: the list then shows it, and scrolls to it once its row
    /// exists (the rows change on the next update, which keeps the selection).
    private func follow(_ items: Set<HomebrewItem>, shown: [HomebrewRow.ID], proxy: ScrollViewProxy) {
        // Clicking an empty spot clears the selection: the Homebrew line takes it back.
        guard !items.isEmpty else {
            selection = [.overview]
            return
        }
        if let changed = model.listShowing(
            items.packageIDs, query: query, filter: filter, keeping: keptInView)
        {
            query = changed.query
            filter = changed.filter
        }
        guard items.count == 1, let id = items.packageIDs.first else { return }
        if shown.contains(id) {
            proxy.scrollTo(id)
        } else {
            pendingScroll = id
        }
    }

    private func packageRow(_ row: HomebrewRow) -> some View {
        HomebrewPackageRow(row: row)
            .tag(HomebrewItem.package(row.id))
    }

    /// The filter stays in view during a search too: it applies to the results.
    private func header(_ rows: [HomebrewRow]) -> some View {
        VStack(spacing: 6) {
            Picker("Show", selection: $filter) {
                Text("All").tag(HomebrewFilter.all)
                Text("Updates (\(model.upgradable.count))").tag(HomebrewFilter.updates)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            if isSearching {
                HStack(spacing: 6) {
                    Text("^[\(rows.count) result](inflect: true) · \(rows.count { $0.isInstalled }) installed")
                    if model.isSearching {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.installed.isEmpty, model.isLoading {
            ProgressView()
        } else if filter == .updates, !isSearching {
            Text("Everything is up to date").foregroundStyle(.secondary)
        } else if isSearching, model.isSearching {
            ProgressView()
        } else {
            Text("No package found").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func contextMenu(_ rows: [HomebrewRow]) -> some View {
        let toUpgrade = rows.filter { $0.state == .updateAvailable }
        let installed = rows.filter(\.isInstalled)
        if !toUpgrade.isEmpty {
            Button("Upgrade") { model.upgrade(toUpgrade.map(\.package.ref)) }
                .disabled(model.isBusy)
        }
        if rows.count == 1, let row = rows.first, !row.isInstalled {
            Button("Install") { model.install(row.package.ref) }
                .disabled(model.isBusy)
        }
        PinMenuItems(model: model, rows: rows)
        if rows.count == 1, let homepage = rows.first?.package.homepage {
            Link(destination: homepage) { Text("Open Website") }
        }
        if !installed.isEmpty {
            Divider()
            Button("Uninstall…") { model.prepareUninstall(Set(installed.map(\.id))) }
                .disabled(model.isBusy)
        }
    }
}

/// The end of a search cut short: how much shows, and a link to the rest, as Notes ends a cut
/// section with "Show More". HIG Search fields: "Provide the most relevant search results first
/// to minimize the need for someone to scroll". Not a package: it cannot be selected.
private struct MoreResultsRow: View {
    let more: HomebrewModule.MoreResults
    let isLoading: Bool
    let showMore: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("\(more.shown) of \(more.found)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if isLoading {
                ProgressView().controlSize(.small)
            }
            Button("Show More", action: showMore)
                .buttonStyle(.link)
                .disabled(isLoading)
        }
        .font(.caption)
        .padding(.vertical, 4)
    }
}

/// Pin and Unpin for the selected rows, each counting only the packages it applies to: a mixed
/// selection shows both. One row names the version brew pins: its installed one, not the
/// app's own version shown for a cask that updates itself. Shown only when they apply (HIG
/// Context menus: "Hide unavailable menu items, don't dim them").
private struct PinMenuItems: View {
    let model: HomebrewModule
    let rows: [HomebrewRow]

    var body: some View {
        let toPin = rows.toPin
        let toUnpin = rows.toUnpin
        if !toPin.isEmpty {
            Button {
                model.pin(toPin.map(\.package.ref))
            } label: {
                if rows.count == 1 {
                    Text("Pin Version \(toPin[0].package.installedVersion)")
                } else {
                    Text("Pin ^[\(toPin.count) Package](inflect: true)")
                }
            }
            .disabled(model.isBusy)
        }
        if !toUnpin.isEmpty {
            Button {
                model.unpin(toUnpin.map(\.package.ref))
            } label: {
                if rows.count == 1 {
                    Text("Unpin Version \(toUnpin[0].package.installedVersion)")
                } else {
                    Text("Unpin ^[\(toUnpin.count) Package](inflect: true)")
                }
            }
            .disabled(model.isBusy)
        }
    }
}

/// A package on two lines: its name, then its type and version; its state on the trailing side.
private struct HomebrewPackageRow: View {
    let row: HomebrewRow

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(verbatim: row.package.displayName)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if row.package.isPinned {
                        Image(systemName: "pin.fill")
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            // The state on the trailing side already says "Pinned".
                            .accessibilityHidden(true)
                    }
                }
                Text("\(Text(row.kindName)) · \(row.versionText)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            StateLabel(row: row, placement: .list)
                .font(.caption)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.vertical, 2)
    }
}

/// A package's state. Orange only for an update: it is the one that asks for action (HIG: use
/// color to convey meaning, not as decoration).
struct StateLabel: View {
    /// Where the state shows. The list is dense: a pinned package says "Pinned", and an update
    /// is its icon alone, so the version beside it has room. Its shape says it too, not only its
    /// color (HIG › Color); the title stays for VoiceOver and shows on hover. The details say
    /// "pinned" with their checkbox, and keep the words of an update, which teach the icon.
    enum Placement {
        case list
        case details
    }

    let row: HomebrewRow
    let placement: Placement

    /// On a selected row of a focused list, the row's own text color: orange may not read on
    /// the accent color (it is orange itself when the user picked orange).
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        switch row.state {
        case .installed where placement == .list && row.package.isPinned,
            .dependency where placement == .list && row.package.isPinned:
            Text("Pinned").foregroundStyle(.secondary)
        case .updateAvailable where placement == .list:
            Label("Update available", systemImage: "arrow.up.circle.fill")
                .labelStyle(.iconOnly)
                .font(.body)
                .foregroundStyle(prominence == .increased ? Color.primary : Color.orange)
                .help(Text("Update available"))
        case .updateAvailable:
            Label("Update available", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange)
        case .installed where row.package.details.updatesItself:
            // brew leaves these apps alone: they update themselves.
            Text("Updates itself").foregroundStyle(.secondary)
        case .installed:
            Text("Installed").foregroundStyle(.secondary)
        case .dependency:
            Text("Dependency").foregroundStyle(.secondary)
        case .notInstalled:
            // Secondary, as the other states: tertiary was hard to read (HIG › Color, contrast).
            Text("Not installed").foregroundStyle(.secondary)
        }
    }
}
