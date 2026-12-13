// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Asks before uninstalling, and names what will go: each package with its size, and, when
/// other installed packages need one of them, which ones could stop working.
///
/// HIG (Alerts › Buttons): the buttons name the action ("Uninstall", "Keep abseil") rather
/// than "OK". No button is the default, so Return removes nothing: "If you want to encourage
/// people to read an alert and not just automatically press Return to dismiss it, avoid
/// making any button the default button." Escape and Cancel back out.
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
            // HIG: "you don't want to make a Cancel button the default button".
            Button("Cancel", role: .cancel) { model.cancelUninstall() }
                .keyboardShortcut(.cancelAction)
            if plan.needed.isEmpty {
                // The user chose to uninstall: not the destructive style, which HIG keeps for
                // "a destructive action people didn't deliberately choose".
                Button("Uninstall") { model.confirmUninstall(includingNeeded: true) }
            } else {
                // Breaking the packages listed above is what they did not choose.
                Button("Uninstall All", role: .destructive) { model.confirmUninstall(includingNeeded: true) }
                    .foregroundStyle(.red)
                if !plan.safe.isEmpty {
                    Button(keepTitle) { model.confirmUninstall(includingNeeded: false) }
                }
            }
        }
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
        serviceNote
        uncheckedNote
        PackageBox {
            ForEach(plan.items) { item in
                PackageLine(
                    name: item.package.displayName,
                    detail: Text("\(item.package.kind.label) · \(sizeText(item.size))"))
            }
        }
    }

    private var safeMessage: Text {
        // One package is "it", as in the title ("Uninstall colima?"), not "they".
        let one = plan.items.count == 1
        let removed = one ? Text("It will be removed from this Mac.") : Text("They will be removed from this Mac.")
        let freed = plan.totalSize.map { Text("This frees about \($0.formatted(.byteCount(style: .file))).") }
        let reinstall =
            one ? Text("You can reinstall it from the search.") : Text("You can reinstall them from the search.")
        // Only what was checked is said to be safe; the note below names the others.
        let rest: Text =
            switch plan.safetyClaim {
            case .allChecked where one:
                Text("No other package needs it. You can reinstall it from the search.")
            case .allChecked:
                Text("No other package needs them. You can reinstall them from the search.")
            case .someChecked:
                Text("\(Text("No other package needs \(names(plan.checkedSafe)).")) \(reinstall)")
            case .noneChecked:
                reinstall
            }
        guard let freed else { return Text("\(removed) \(rest)") }
        return Text("\(removed) \(freed) \(rest)")
    }

    /// `brew uses` failed for these: the sheet does not claim they are safe (HIG › Alerts: do
    /// not hide how serious a situation is). They are not forced, so brew refuses them if
    /// another installed package needs them (`brew uninstall` checks its dependents).
    @ViewBuilder
    private var uncheckedNote: some View {
        if !plan.unchecked.isEmpty {
            Label {
                Text(verbatim: uncheckedMessage)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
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

    /// brew uninstall leaves a service running and registered, out of sight: Nifto stops it
    /// first, and says so here. One an administrator started stays loaded: the command
    /// that stops it, to copy.
    @ViewBuilder
    private var serviceNote: some View {
        let stopped = plan.servicesToStop
        if stopped.count == 1, let name = stopped.first?.package.displayName {
            Text("The service of \(name) will be stopped, then \(name) will be uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        } else if !stopped.isEmpty {
            Text("The services of \(names(stopped)) will be stopped, then these formulae will be uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(plan.administratorServices) { item in
            VStack(alignment: .leading, spacing: 4) {
                administratorNote(item.package.displayName)
                    .fixedSize(horizontal: false, vertical: true)
                CommandToCopy(
                    command: BrewService.administratorStopCommand(item.service?.name ?? item.package.displayName))
            }
        }
    }

    private func administratorNote(_ name: String) -> Text {
        Text("An administrator started the service of \(name): it stays loaded. To stop it, run in Terminal:")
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
        serviceNote
        uncheckedNote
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
        guard !plan.checkedSafe.isEmpty else { return risk }
        // French makes the verb agree with the list: one key for one name, one for several.
        let safe =
            plan.checkedSafe.count == 1
            ? Text("\(names(plan.checkedSafe)) can be uninstalled safely.")
            : Text("\(names(plan.checkedSafe)) can all be uninstalled safely.")
        return Text("\(risk) \(safe)")
    }

    private var keepTitle: LocalizedStringKey {
        "Keep \(names(plan.needed))"
    }

    /// Two sentences, each translated: one line of code each.
    private var uncheckedMessage: String {
        let unchecked = String(localized: "Nifto could not check whether other packages use \(names(plan.unchecked)).")
        let refusal =
            plan.unchecked.count == 1
            ? String(localized: "Homebrew refuses to uninstall it if one of them needs it.")
            : String(localized: "Homebrew refuses to uninstall them if one of them needs them.")
        return unchecked + " " + refusal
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
    /// What `brew cleanup` would remove, and the same with every downloaded file.
    let standard: BrewCleanupPreview
    let full: BrewCleanupPreview?
    let unused: [String]
    let onDismiss: () -> Void

    /// Unticked each time: the heaviest option applies only when chosen on the spot.
    @State private var pruneAllCache = false

    private var choice: CleanupChoice {
        CleanupChoice(standard: standard, full: full, unused: unused, pruneAll: pruneAllCache)
    }

    /// The analysis that matches the box, so the list shows what will go.
    private var preview: BrewCleanupPreview { choice.preview }

    var body: some View {
        ConfirmationSheet {
            Text("Clean up Homebrew?").font(.headline)
            message
                .fixedSize(horizontal: false, vertical: true)

            if !preview.items.isEmpty {
                blockTitle(filesTitle, detail: preview.freedSpace.map { Text("about \($0)") })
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
                        PackageLine(name: name, detail: Text(BrewPackageKind.formula.label))
                    }
                }
            }

            // Here rather than in Settings: the choice is made where it applies, and the
            // message above follows it.
            Toggle("Also delete all downloaded files in the cache", isOn: $pruneAllCache)
                .toggleStyle(.checkbox)
                .padding(.top, 4)
        } buttons: {
            // No default button: Return deletes nothing (HIG › Alerts › Buttons).
            Button("Cancel", role: .cancel, action: onDismiss)
                .keyboardShortcut(.cancelAction)
            Button("Clean Up") {
                onDismiss()
                model.cleanup(pruneAllCache: pruneAllCache)
            }
            // Only downloaded files to delete: nothing goes until the box is ticked.
            .disabled(!choice.canCleanUp)
        }
    }

    /// One sentence per part that goes, so the message never names what is not there.
    private var message: Text {
        guard choice.canCleanUp else {
            // Only downloaded files are left: the box below is the one way to delete them.
            if let freed = full?.freedSpace {
                return Text("The cache holds about \(freed) of downloaded files.")
            }
            return Text("The cache holds downloaded files.")
        }
        let sentences = choice.parts.map(sentence) + [Text("No package you use is affected.")]
        return sentences.dropFirst().reduce(sentences[0]) { Text("\($0) \($1)") }
    }

    /// Names only what the list holds.
    private var filesTitle: Text {
        switch (preview.oldVersions.isEmpty, preview.cachedFiles.isEmpty) {
        case (false, false): Text("Old versions and cache")
        case (false, true): Text("Old versions")
        case (true, _): Text("Cache")
        }
    }

    private func sentence(_ part: CleanupChoice.Part) -> Text {
        switch part {
        case .oldVersions: Text("Old versions will be deleted.")
        case .cachedFiles: Text("Old downloads in the cache will be deleted.")
        case .allDownloads: Text("All downloaded files in the cache will be deleted.")
        case .unusedDependencies: Text("Unused dependencies will be uninstalled.")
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
