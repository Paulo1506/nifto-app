// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import SwiftUI

/// What can be done with a row of the Sources table: its context menu, and the ⋯ menu under the table.
struct HomebrewSourceMenu: View {
    enum Place {
        /// What does not apply is left out (HIG › Context menus: "Hide unavailable menu items, don't dim them").
        case contextMenu
        /// What does not apply is dimmed: people open the menu to learn what it holds (HIG › Menus › Labels).
        case bar
    }

    let model: HomebrewModule
    /// nil: no single row selected, or no sources to show. The menu is then a source's, all dimmed.
    let row: SourceRow?
    let place: Place
    let ask: (TrustQuestion) -> Void
    /// Selects this package in the list.
    let showPackage: (HomebrewRow.ID) -> Void

    var body: some View {
        switch row?.kind {
        case .source(let tap): sourceItems(tap)
        case nil: sourceItems(nil)
        case .formula(let name): packageItems(name, isCask: false)
        case .cask(let name): packageItems(name, isCask: true)
        }
    }

    @ViewBuilder
    private func sourceItems(_ tap: BrewTap?) -> some View {
        trustItem("Trust Source…", trustQuestion)
        trustItem("Stop Trusting Source…", stopQuestion)
        item("Remove Source…", action: row?.removableSource.map { tap in { model.planRemoval(of: tap) } })
            .disabled(cannotAsk)
        if place == .bar || asksSomething || row?.removableSource != nil { Divider() }
        item(
            "Show in Finder",
            action: tap.map { tap in
                // Selected in the folder around it, not opened: opening a source named "x.app" could launch it.
                { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: tap.path)]) }
            })
        item(
            "Copy Source Name",
            action: tap.map { tap in
                {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tap.name, forType: .string)
                }
            })
    }

    @ViewBuilder
    private func packageItems(_ name: String, isCask: Bool) -> some View {
        let id = SourceRows.id(ofPackage: name, isCask: isCask)
        // None when it is not installed, or hidden by brew.
        let listed = model.installed.first { SourceRows.id(ofPackage: $0.name, isCask: $0.kind == .cask) == id }
        trustItem("Trust Package…", trustQuestion)
        trustItem("Stop Trusting Package…", stopQuestion)
        if place == .bar || (asksSomething && listed != nil) { Divider() }
        item("Show in List", action: listed.map { package in { showPackage(package.id) } })
    }

    // MARK: Trust

    private var trustQuestion: TrustQuestion? {
        guard let row, let sources = model.taps.sources else { return nil }
        return TrustQuestion.trust(row, in: sources)
    }

    private var stopQuestion: TrustQuestion? {
        guard let row, let sources = model.taps.sources else { return nil }
        return TrustQuestion.stopTrusting(row, in: sources, installed: model.installed)
    }

    private var asksSomething: Bool { trustQuestion != nil || stopQuestion != nil }

    private func trustItem(_ title: LocalizedStringKey, _ question: TrustQuestion?) -> some View {
        item(title, action: question.map { question in { ask(question) } })
            .disabled(cannotAsk)
    }

    /// Uninstall and Remove Source ask in a sheet too: one at a time.
    private var cannotAsk: Bool { model.isBusy || model.isPreparingQuestion }

    // MARK: An item

    /// - Parameter action: nil when it does not apply to the row.
    @ViewBuilder
    private func item(_ title: LocalizedStringKey, action: (() -> Void)?) -> some View {
        if let action {
            Button(title, action: action)
        } else if place == .bar {
            Button(title) {}.disabled(true)
        }
    }
}
