// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The package list: installed packages, plus what a search found, each with its state.
/// Select one or several rows (⌘-click, ⇧-click, as in Finder) to act on them together.
struct HomebrewPackagesSection: View {
    let model: HomebrewModule
    let query: String

    @State private var filter: HomebrewFilter = .all
    @State private var selection = Set<HomebrewRow.ID>()
    @State private var showsAll = false
    @State private var confirmsUpgradeAll = false

    /// Rows shown before "Show N more packages": enough to see the updates and a few others.
    private static let collapsedCount = 12
    private static let rowHeight: CGFloat = 24
    private static let headerHeight: CGFloat = 28

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let rows = model.rows(query: query, filter: filter)
        let visible = showsAll || isSearching ? rows : Array(rows.prefix(Self.collapsedCount))
        let selected = rows.filter { selection.contains($0.id) }

        HomebrewSection("Packages") {
            if isSearching {
                searchSummary(rows)
            }
            // An empty table would show only its headers: a sentence says it better.
            if visible.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            } else {
                table(visible)
            }
            // Under the table, not above: the rows must not move under the pointer when
            // a click selects one.
            if !selected.isEmpty {
                selectionBar(selected)
            }
            if visible.count < rows.count {
                Button("Show \(rows.count - visible.count) More Packages") { showsAll = true }
                    .buttonStyle(.link)
            }
        } accessory: {
            HStack(spacing: 12) {
                Picker("Show", selection: $filter) {
                    Text("All").tag(HomebrewFilter.all)
                    Text("Updates (\(model.upgradable.count))").tag(HomebrewFilter.updates)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Button("Upgrade All…") { confirmsUpgradeAll = true }
                    .disabled(model.upgradable.isEmpty || model.isBusy)
            }
        }
        .onChange(of: rows.map(\.id)) { _, ids in
            // A package that left the list (uninstalled, filtered out) leaves the selection too.
            selection.formIntersection(ids)
        }
        .confirmationDialog(Text("Upgrade all packages?"), isPresented: $confirmsUpgradeAll) {
            Button("Upgrade All") { model.upgrade() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Packages to upgrade: \(model.upgradable.count). This can take several minutes.")
        }
        .sheet(item: Binding(get: { model.uninstallPlan }, set: { if $0 == nil { model.cancelUninstall() } })) {
            UninstallConfirmation(model: model, plan: $0)
        }
    }

    private func searchSummary(_ rows: [HomebrewRow]) -> some View {
        HStack(spacing: 6) {
            Text("^[\(rows.count) result](inflect: true) · \(rows.count { $0.isInstalled }) installed")
            if model.isSearching {
                ProgressView().controlSize(.small)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    /// Acts on the selected rows. Each button counts only the rows it applies to.
    private func selectionBar(_ selected: [HomebrewRow]) -> some View {
        let toUpgrade = selected.filter { $0.state == .updateAvailable }
        let toUninstall = selected.filter(\.isInstalled)
        return HStack(spacing: 12) {
            Text("^[\(selected.count) selected](inflect: true)")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Upgrade") { model.upgrade(toUpgrade.map(\.package.ref)) }
                .disabled(toUpgrade.isEmpty || model.isBusy)
            Button {
                model.prepareUninstall(Set(toUninstall.map(\.id)))
            } label: {
                HStack(spacing: 6) {
                    if model.isPreparingUninstall { ProgressView().controlSize(.small) }
                    Text("Uninstall…")
                }
            }
            .disabled(toUninstall.isEmpty || model.isBusy || model.isPreparingUninstall)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }

    private func table(_ rows: [HomebrewRow]) -> some View {
        Table(rows, selection: $selection) {
            TableColumn("Name") { row in
                Text(verbatim: row.package.displayName)
                    .fontWeight(.medium)
            }
            .width(min: 120, ideal: 170)
            TableColumn("Description") { row in
                Text(verbatim: row.package.summary ?? "")
                    .foregroundStyle(.secondary)
                    .help(Text(verbatim: row.package.summary ?? ""))
            }
            .width(min: 120, ideal: 280)
            TableColumn("Type") { row in
                Text(row.package.kind == .formula ? "Formula" : "Cask")
                    .foregroundStyle(.secondary)
            }
            .width(60)
            TableColumn("Version") { row in
                Text(verbatim: row.newVersion.map { "\(row.version) → \($0)" } ?? row.version)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 150)
            TableColumn("State") { row in
                StateLabel(state: row.state)
            }
            .width(min: 150, ideal: 150)
            TableColumn("") { row in
                rowAction(row)
            }
            .width(90)
        }
        .tableStyle(.bordered(alternatesRowBackgrounds: true))
        .scrollDisabled(true)
        .frame(height: Self.headerHeight + CGFloat(rows.count) * Self.rowHeight)
        .contextMenu(forSelectionType: HomebrewRow.ID.self) { ids in
            contextMenu(rows.filter { ids.contains($0.id) })
        }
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
    private func rowAction(_ row: HomebrewRow) -> some View {
        switch row.state {
        case .updateAvailable:
            Button("Upgrade") { model.upgrade([row.package.ref]) }
                // Mini: a bordered button that still fits a standard 24 pt row.
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
        case .notInstalled:
            Button("Install") { model.install(row.package.ref) }
                // Mini: a bordered button that still fits a standard 24 pt row.
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
        case .installed, .dependency:
            EmptyView()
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
        if rows.count == 1, let row = rows.first {
            if !row.isInstalled {
                Button("Install") { model.install(row.package.ref) }
                    .disabled(model.isBusy)
            }
            if let homepage = row.package.homepage {
                Link(destination: homepage) { Text("Open Website") }
            }
        }
        if !installed.isEmpty {
            Divider()
            Button("Uninstall…") { model.prepareUninstall(Set(installed.map(\.id))) }
                .disabled(model.isBusy)
        }
    }
}

/// A row's state. Orange only for an update: it is the one that asks for action (HIG: use
/// color to convey meaning, not as decoration).
private struct StateLabel: View {
    let state: HomebrewRow.State

    var body: some View {
        switch state {
        case .updateAvailable:
            Label("Update available", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange)
        case .installed:
            Text("Installed").foregroundStyle(.secondary)
        case .dependency:
            Text("Dependency").foregroundStyle(.secondary)
        case .notInstalled:
            Text("Not installed").foregroundStyle(.tertiary)
        }
    }
}
