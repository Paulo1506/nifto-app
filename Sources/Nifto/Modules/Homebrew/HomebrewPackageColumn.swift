// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The list: the Homebrew and Sources lines, fixed on top, then the installed packages and what a
/// search found, each with its state. Select one or several lines (⌘-click, ⇧-click, as in Finder)
/// to see them in the details, where the actions are.
struct HomebrewPackageColumn: View {
    let model: HomebrewModule
    /// The toolbar's search. Cleared when it hides a package picked in the details.
    @Binding var query: String
    /// The list's filter: All, Updates or Services.
    @Binding var filter: HomebrewFilter
    @Binding var selection: Set<HomebrewItem>

    /// A package picked in the details whose row is not in the list yet: brought into view once
    /// the list shows it.
    @State private var pendingScroll: HomebrewRow.ID?
    /// Selected packages the Updates filter keeps showing although they are no longer updates
    /// (pinned or upgraded from their details), until the selection, the filter or the search
    /// changes: their details stay in place instead of jumping to the Homebrew line.
    @State private var keptInView: Set<HomebrewRow.ID> = []
    /// The part that has the keyboard. ↑ from the first package goes to the Sources line, then to
    /// the Homebrew line; ↓ comes back.
    @FocusState private var focus: Part?

    private enum Part {
        case overview, sources, list
    }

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
            fixedLines(firstShown: firstShown)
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
                .focused($focus, equals: .list)
                .simultaneousGesture(TapGesture().onEnded { focus = .list })
                .onKeyPress(keys: [.upArrow]) { move($0, firstShown: firstShown) }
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
                .onChange(of: filter) { _, chosen in
                    keptInView = []
                    // A service may have stopped or crashed since the last read.
                    if chosen == .services { model.readServices() }
                }
                .onChange(of: query) { keptInView = [] }
            }
        }
    }

    /// The lines above the list. Outside it, so they never scroll away: the first carries the
    /// running command and Stop (HIG › Progress indicators: progress "in a consistent location").
    private func fixedLines(firstShown: HomebrewRow.ID?) -> some View {
        // A package selected with one of them is the one the details show.
        let selectsSources = selection.packageIDs.isEmpty && selection.contains(.sources)
        let selectsOverview = selection.packageIDs.isEmpty && !selectsSources
        return VStack(spacing: 0) {
            HomebrewOverviewRow(model: model, isSelected: selectsOverview, hasFocus: focus == .overview) {
                select(.overview)
            }
            .modifier(FixedLineKeyboard(focus: $focus, part: .overview) { move($0, firstShown: firstShown) })
            HomebrewSourcesRow(model: model, isSelected: selectsSources, hasFocus: focus == .sources) {
                select(.sources)
            }
            .modifier(FixedLineKeyboard(focus: $focus, part: .sources) { move($0, firstShown: firstShown) })
        }
        // Reached with Tab too: a line takes the selection, as a row of a list does, so the
        // keyboard focus always shows.
        .onChange(of: focus) { _, part in
            switch part {
            case .overview: selection = [.overview]
            case .sources: selection = [.sources]
            case .list, nil: break
            }
        }
    }

    /// Selects the line and gives it the keyboard.
    private func select(_ item: HomebrewItem) {
        selection = [item]
        focus =
            switch item {
            case .overview: .overview
            case .sources: .sources
            case .package: .list
            }
    }

    /// ↑ and ↓ between the fixed lines and the list. With a modifier (⇧↑ extends the selection),
    /// or where the list moves by itself, the key is left to it.
    private func move(_ press: KeyPress, firstShown: HomebrewRow.ID?) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: Self.movingModifiers) else { return .ignored }
        let next =
            press.key == .upArrow
            ? HomebrewItem.lineAbove(selection, firstShown: firstShown)
            : HomebrewItem.lineBelow(selection, firstShown: firstShown)
        guard let next else { return .ignored }
        select(next)
        return .handled
    }

    /// A fixed line is part of the list for the keyboard, though outside it: drawn as a selected row
    /// in a focused list, without the focus ring the list does not draw either.
    private struct FixedLineKeyboard: ViewModifier {
        let focus: FocusState<Part?>.Binding
        let part: Part
        let move: (KeyPress) -> KeyPress.Result

        func body(content: Content) -> some View {
            content
                .focusable()
                .focused(focus, equals: part)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow], action: move)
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
        HomebrewPackageRow(row: row, showsService: filter == .services)
            .tag(HomebrewItem.package(row.id))
    }

    /// The filter stays in view during a search too: it applies to the results.
    private func header(_ rows: [HomebrewRow]) -> some View {
        VStack(spacing: 6) {
            HomebrewFilterControl(
                filter: $filter, updateCount: model.updates.areUnreadable ? nil : model.upgradable.count)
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
        } else if filter == .updates, !isSearching, model.updates.areUnreadable {
            Text("Nifto could not read the list of updates from Homebrew.").foregroundStyle(.secondary)
        } else if filter == .updates, !isSearching {
            Text("Everything is up to date").foregroundStyle(.secondary)
        } else if filter == .services, !isSearching {
            ServicesEmptyState(content: model.services.content)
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
        // Last before Uninstall, in a group of its own: the service commands act on the
        // service, not on the package.
        ServiceMenuItems(model: model, rows: rows)
        if !installed.isEmpty {
            Divider()
            Button("Uninstall…") { model.prepareUninstall(Set(installed.map(\.id))) }
                .disabled(model.isBusy || model.isPreparingQuestion)
        }
    }
}

/// The Services filter with no row: not read yet, unreadable, or no formula has a service.
private struct ServicesEmptyState: View {
    let content: ServicesStore.Content

    var body: some View {
        switch content {
        case .notRead:
            ProgressView()
        case .unreadable:
            Text("Nifto could not read the services from Homebrew.").foregroundStyle(.secondary)
        case .read:
            VStack(spacing: 4) {
                Text("No Services").foregroundStyle(.secondary)
                Text("A formula such as a database can run in the background as a service. Its state shows here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 8)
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
