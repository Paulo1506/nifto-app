// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Asks before uninstalling, and names what will go: each package with its size, and, when
/// other installed packages need one of them, which ones could stop working.
///
/// HIG (Alerts): the title says what happens, the buttons name the action ("Uninstall",
/// "Keep abseil") rather than "OK", and the safe choice is the default when there is a risk.
struct UninstallConfirmation: View {
    let model: HomebrewModule
    let plan: UninstallPlan

    var body: some View {
        ConfirmationSheet {
            if plan.needed.isEmpty {
                safeContent
            } else {
                riskyContent
            }
        } buttons: {
            // With a risk and nothing safe to keep, Cancel is the safe default.
            if !plan.needed.isEmpty, plan.safe.isEmpty {
                Button("Cancel", role: .cancel) { model.cancelUninstall() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { model.cancelUninstall() }
                    .keyboardShortcut(.cancelAction)
            }
            if plan.needed.isEmpty {
                Button("Uninstall", role: .destructive) { model.confirmUninstall(includingNeeded: true) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Uninstall All", role: .destructive) { model.confirmUninstall(includingNeeded: true) }
                    .foregroundStyle(.red)
                if !plan.safe.isEmpty {
                    Button(keepTitle) { model.confirmUninstall(includingNeeded: false) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        // Escape always cancels, whichever button is the default.
        .onExitCommand(perform: model.cancelUninstall)
    }

    // MARK: Nothing else needs them

    @ViewBuilder
    private var safeContent: some View {
        if plan.items.count == 1, let item = plan.items.first {
            Text("Uninstall \(item.package.displayName)?").font(.headline)
        } else {
            Text("Uninstall ^[\(plan.items.count) package](inflect: true)?").font(.headline)
        }
        safeMessage
            .fixedSize(horizontal: false, vertical: true)
        pinnedNote
        PackageBox {
            ForEach(plan.items) { item in
                PackageLine(
                    name: item.package.displayName,
                    detail: Text("\(kindName(item.package.kind)) · \(sizeText(item.size))"))
            }
        }
    }

    private var safeMessage: Text {
        // One package is "it", as in the title ("Uninstall colima?"), not "they".
        let one = plan.items.count == 1
        let removed = one ? Text("It will be removed from this Mac.") : Text("They will be removed from this Mac.")
        let freed = plan.totalSize.map { Text("This frees about \($0.formatted(.byteCount(style: .file))).") }
        let rest =
            one
            ? Text("No other package needs it. You can reinstall it from the search.")
            : Text("No other package needs them. You can reinstall them from the search.")
        guard let freed else { return Text("\(removed) \(rest)") }
        return Text("\(removed) \(freed) \(rest)")
    }

    /// brew refuses to uninstall a pinned package: Nifto unpins it first, and says so here, so
    /// one confirmation covers both.
    @ViewBuilder
    private var pinnedNote: some View {
        if plan.pinned.count == 1, let item = plan.pinned.first {
            Text("\(item.package.displayName) is pinned: it will be unpinned, then uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        } else if !plan.pinned.isEmpty {
            Text("\(names(plan.pinned)) are pinned: they will be unpinned, then uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Some are needed by others

    @ViewBuilder
    private var riskyContent: some View {
        if plan.needed.count == 1, let item = plan.needed.first {
            Text("\(item.package.displayName) is used by other packages").font(.headline)
        } else {
            Text("^[\(plan.needed.count) package](inflect: true) are used by other packages").font(.headline)
        }
        riskyMessage
            .fixedSize(horizontal: false, vertical: true)
        pinnedNote
        PackageBox {
            ForEach(dependents, id: \.self) { name in
                PackageLine(name: name, detail: Text("Installed"))
            }
        }
    }

    private var dependents: [String] {
        var seen = Set<String>()
        return plan.needed.flatMap { plan.dependents[$0.id] ?? [] }.filter { seen.insert($0).inserted }
    }

    private var riskyMessage: Text {
        let needed = names(plan.needed)
        let others = ListFormatter.localizedString(byJoining: dependents)
        let risk = Text("Uninstalling \(needed) may stop \(others) from working.")
        guard !plan.safe.isEmpty else { return risk }
        // French makes the verb agree with the list: one key for one name, one for several.
        let safe =
            plan.safe.count == 1
            ? Text("\(names(plan.safe)) can be uninstalled safely.")
            : Text("\(names(plan.safe)) can all be uninstalled safely.")
        return Text("\(risk) \(safe)")
    }

    private var keepTitle: LocalizedStringKey {
        "Keep \(names(plan.needed))"
    }

    private func names(_ items: [UninstallPlan.Item]) -> String {
        ListFormatter.localizedString(byJoining: items.map(\.package.displayName))
    }

    private func sizeText(_ size: Int64?) -> String {
        size?.formatted(.byteCount(style: .file)) ?? "—"
    }
}

/// Asks before cleaning up, and lists both parts of the job: old versions and cache, then
/// the unused dependencies, named one by one since those are real packages being removed.
struct CleanupConfirmation: View {
    let model: HomebrewModule
    let preview: BrewCleanupPreview
    let unused: [String]
    let onDismiss: () -> Void

    var body: some View {
        ConfirmationSheet {
            Text("Clean up Homebrew?").font(.headline)
            message
                .fixedSize(horizontal: false, vertical: true)

            if !preview.items.isEmpty {
                blockTitle(
                    Text("Old versions and cache"),
                    detail: preview.freedSpace.map { Text("about \($0)") })
                PackageBox {
                    ForEach(preview.oldVersions, id: \.path) { item in
                        if let old = item.oldVersion {
                            PackageLine(
                                name: "\(old.name) \(old.version)",
                                detail: Text("Old version · \(item.size ?? "—")"))
                        }
                    }
                    if !preview.cachedFiles.isEmpty {
                        PackageLine(
                            name: String(localized: "Cached downloads"),
                            detail: Text("^[\(preview.cachedFiles.count) file](inflect: true)"))
                    }
                }
            }

            if !unused.isEmpty {
                blockTitle(
                    Text("Unused dependencies"), detail: Text("^[\(unused.count) package](inflect: true)"))
                PackageBox {
                    ForEach(unused, id: \.self) { name in
                        PackageLine(name: name, detail: Text("Formula"))
                    }
                }
            }
        } buttons: {
            Button("Cancel", role: .cancel, action: onDismiss)
                .keyboardShortcut(.cancelAction)
            Button("Clean Up") {
                onDismiss()
                model.cleanup()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private var message: Text {
        switch (model.pruneAllCache, unused.isEmpty) {
        case (true, true):
            Text("Old versions and all downloaded files will be deleted. No package you use is affected.")
        case (true, false):
            // A trailing backslash joins the lines: the key stays one sentence.
            Text(
                """
                Old versions and all downloaded files will be deleted. \
                Unused dependencies will be uninstalled. No package you use is affected.
                """)
        case (false, true):
            Text("Old versions and the cache will be deleted. No package you use is affected.")
        case (false, false):
            Text(
                """
                Old versions and the cache will be deleted. \
                Unused dependencies will be uninstalled. No package you use is affected.
                """)
        }
    }

    private func blockTitle(_ title: Text, detail: Text?) -> some View {
        HStack(spacing: 4) {
            title.fontWeight(.semibold)
            if let detail {
                Text(verbatim: "·").foregroundStyle(.secondary)
                detail.foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.top, 4)
    }
}

// MARK: Shared parts

/// An alert-sized sheet: a text block, then the buttons at the trailing edge.
private struct ConfirmationSheet<Content: View, Buttons: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            HStack {
                Spacer()
                buttons
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// The list of what an action will touch, in a light inset box.
private struct PackageBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 180)
        .fixedSize(horizontal: false, vertical: true)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }
}

private struct PackageLine: View {
    let name: String
    let detail: Text

    var body: some View {
        HStack {
            Text(verbatim: name).fontWeight(.medium)
            Spacer()
            detail.foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

func kindName(_ kind: BrewPackageKind) -> LocalizedStringResource {
    kind == .formula ? "Formula" : "Cask"
}
