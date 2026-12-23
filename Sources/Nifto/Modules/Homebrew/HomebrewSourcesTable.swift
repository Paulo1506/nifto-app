// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import SwiftUI

/// The sources, each opening on its packages (HIG › Lists and tables: an outline view shows hierarchical data).
struct HomebrewSourcesTable: View {
    let model: HomebrewModule
    let rows: [SourceRow]
    /// Whether brew has a trust list. Not worked out from the rows: with none, the column would be missing, then
    /// push Packages out of view once the first source shows.
    let showsTrust: Bool
    @Binding var selection: Set<SourceRow.ID>
    @Binding var expanded: Set<SourceRow.ID>
    /// Selects this package in the list.
    let showPackage: (HomebrewRow.ID) -> Void

    var body: some View {
        // No column has a fixed or a maximum width: a translation may be longer.
        Table(of: SourceRow.self, selection: $selection) {
            TableColumn("Source") { SourceCell(row: $0) }
                .width(min: 120, ideal: 150)
            if showsTrust {
                TableColumn("Trust") { SourceTrustCell(trust: $0.trust) }
                    .width(min: 90, ideal: 155)
            }
            TableColumn("Packages") { SourcePackagesCell(row: $0) }
                .width(min: 80, ideal: 110)
        } rows: {
            ForEach(rows) { row in
                if let packages = row.children {
                    DisclosureTableRow(row, isExpanded: isExpanded(row.id)) {
                        ForEach(packages) { package in
                            TableRow(package).contextMenu { menu(for: package) }
                        }
                    }
                    .contextMenu { menu(for: row) }
                } else {
                    TableRow(row).contextMenu { menu(for: row) }
                }
            }
        }
    }

    private func isExpanded(_ id: SourceRow.ID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { isOpen in
                if isOpen { expanded.insert(id) } else { expanded.remove(id) }
            })
    }

    @ViewBuilder
    private func menu(for row: SourceRow) -> some View {
        switch row.kind {
        case .source(let tap):
            Button("Show in Finder") {
                // Selected in the folder around it, not opened: opening a source named "x.app" could launch it.
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: tap.path)])
            }
            Button("Copy Source Name") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tap.name, forType: .string)
            }
        case .formula(let name):
            showInList(name, isCask: false)
        case .cask(let name):
            showInList(name, isCask: true)
        }
    }

    /// Nothing for a package the list does not have: not installed, or hidden by brew.
    @ViewBuilder
    private func showInList(_ name: String, isCask: Bool) -> some View {
        let id = SourceRows.id(ofPackage: name, isCask: isCask)
        if let package = model.installed.first(where: {
            SourceRows.id(ofPackage: $0.name, isCask: $0.kind == .cask) == id
        }) {
            Button("Show in List") { showPackage(package.id) }
        }
    }
}

private struct SourceCell: View {
    let row: SourceRow

    var body: some View {
        Text(verbatim: row.name)
            .foregroundStyle(isOfficial ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(Text(verbatim: row.help))
    }

    private var isOfficial: Bool {
        if case .source(let tap) = row.kind { tap.isOfficial } else { false }
    }
}

private struct SourceTrustCell: View {
    let trust: SourceRow.Trust?

    var body: some View {
        label
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var label: some View {
        switch trust {
        case .official: Label("Official", systemImage: "checkmark.seal").foregroundStyle(.secondary)
        case .trusted: Label("Trusted", systemImage: "checkmark.shield")
        case .someTrusted(let count): Label("Some packages (\(count))", systemImage: "shield.lefthalf.filled")
        case .notTrusted: Label("Not trusted", systemImage: "exclamationmark.shield")
        case .notRequired: Label("Not required", systemImage: "minus").foregroundStyle(.secondary)
        case nil: EmptyView()
        }
    }
}

private struct SourcePackagesCell: View {
    let row: SourceRow

    var body: some View {
        text
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var text: Text {
        switch row.kind {
        case .source(let tap):
            if tap.isOfficial { return Text(verbatim: "—") }
            if row.hidden > 0 { return Text("\(row.packageCount) · \(row.hidden) hidden") }
            if row.packageCount > 0 { return Text(row.packageCount, format: .number) }
            if row.commandCount > 0 { return Text("^[\(row.commandCount) command](inflect: true)") }
            return Text(verbatim: "—")
        case .formula, .cask:
            if row.hidden > 0 { return Text("installed, hidden") }
            return row.isInstalled ? Text("installed") : Text(verbatim: "")
        }
    }
}
