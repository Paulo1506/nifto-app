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
                PackageLine(name: item.package.displayName) {
                    Text("\(item.package.kind.label) · \(sizeText(item.size))")
                }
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
    /// first, and says so here.
    private var serviceNote: ServiceStopNote {
        ServiceStopNote(
            stopped: plan.servicesToStop.map(\.package.displayName),
            administrator: plan.administratorServices.map(\.package.displayName))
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
                PackageLine(name: name) { Text("Installed") }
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
/// the unused dependencies, named one by one since those are real packages being removed, with
/// the state of a service brew would leave behind.
struct CleanupConfirmation: View {
    let model: HomebrewModule
    let onDismiss: () -> Void

    /// Unticked each time: the heaviest option applies only when chosen on the spot.
    @State private var pruneAllCache = false

    var body: some View {
        // The sheet opens once the analysis ran, and a later one never clears it.
        if let choice = model.cleanupChoice(pruneAll: pruneAllCache) {
            ConfirmationSheet {
                CleanupDetails(choice: choice)
            } option: {
                // Here rather than in Settings: the choice is made where it applies, and the
                // message above follows it.
                Toggle("Also delete all downloaded files in the cache", isOn: $pruneAllCache)
                    .toggleStyle(.checkbox)
            } buttons: {
                // No default button: Return deletes nothing (HIG › Alerts › Buttons).
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                cleanUpButton(choice)
                    // Only downloaded files to delete: nothing goes until the box is ticked.
                    .disabled(!choice.canCleanUp)
            }
        }
    }

    /// The user chose to clean up, not to stop a service: the destructive style only when one
    /// is stopped or left loaded. HIG › Alerts › Buttons: "Use the destructive style to identify
    /// a button that performs a destructive action people didn't deliberately choose".
    @ViewBuilder
    private func cleanUpButton(_ choice: CleanupChoice) -> some View {
        if choice.affectsServices {
            Button("Clean Up", role: .destructive, action: cleanUp)
                .foregroundStyle(.red)
        } else {
            Button("Clean Up", action: cleanUp)
        }
    }

    private func cleanUp() {
        onDismiss()
        model.cleanup(pruneAllCache: pruneAllCache)
    }
}

/// What the cleanup confirmation lists: the message, the notes about services, then a block for
/// old versions and cache and one for the unused dependencies.
private struct CleanupDetails: View {
    let choice: CleanupChoice

    /// The analysis that matches the box, so the list shows what will go.
    private var preview: BrewCleanupPreview { choice.preview }

    var body: some View {
        Text("Clean up Homebrew?").font(.headline)
        message
            .fixedSize(horizontal: false, vertical: true)
        ServiceStopNote(
            stopped: choice.servicesToStop.map(\.name), administrator: choice.administratorServices.map(\.name))
        if choice.servicesUnknown {
            Text("Nifto could not read the services from Homebrew.")
                .fixedSize(horizontal: false, vertical: true)
        }
        if !preview.items.isEmpty {
            blockTitle(filesTitle, detail: preview.freedSpace.map { Text("about \($0)") })
            PackageBox {
                ForEach(preview.oldVersions, id: \.path) { item in
                    if let old = item.oldVersion {
                        PackageLine(name: "\(old.name) \(old.version)") {
                            Text("Old version · \(item.size ?? "—")")
                        }
                    }
                }
                if !preview.cachedFiles.isEmpty {
                    PackageLine(name: String(localized: "Cached downloads")) {
                        Text("^[\(preview.cachedFiles.count) file](inflect: true)")
                    }
                }
            }
        }
        if !choice.unusedNames.isEmpty {
            blockTitle(
                Text("Unused dependencies"), detail: Text("^[\(choice.unusedNames.count) package](inflect: true)"))
            PackageBox {
                ForEach(choice.unusedNames, id: \.self) { name in
                    PackageLine(name: name) {
                        // Which line the notes above are about.
                        if let service = choice.serviceLeftBehind(by: name) {
                            ServiceStateLabel(service: service)
                        } else {
                            Text(BrewPackageKind.formula.label)
                        }
                    }
                }
            }
        }
    }

    /// One sentence per part that goes, so the message never names what is not there.
    private var message: Text {
        guard choice.canCleanUp else {
            // Only downloaded files are left: the box below is the one way to delete them.
            if let freed = choice.full?.freedSpace {
                return Text("The cache holds about \(freed) of downloaded files.")
            }
            return Text("The cache holds downloaded files.")
        }
        let reassurance = choice.touchesNothingInUse ? [Text("No package you use is affected.")] : []
        let sentences = choice.parts.map(sentence) + reassurance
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

/// An alert-sized sheet: a text block, then an option and the buttons at the trailing edge.
/// The text block scrolls past 480 pt, so the sheet fits the default 640 pt window (12 old
/// versions, 8 dependencies and two administrator services took 823 pt); the option and the
/// buttons stay in view.
struct ConfirmationSheet<Content: View, Option: View, Buttons: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let option: Option
    @ViewBuilder let buttons: Buttons

    init(
        @ViewBuilder content: () -> Content, @ViewBuilder option: () -> Option = { EmptyView() },
        @ViewBuilder buttons: () -> Buttons
    ) {
        self.content = content()
        self.option = option()
        self.buttons = buttons()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding([.horizontal, .top], 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 480)
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                option
                SheetButtons { buttons }
                    .padding(.top, 8)
            }
            // Away from the edge where the text block, when it scrolls, is cut.
            .padding(.top, 14)
            .padding([.horizontal, .bottom], 20)
        }
        // Not a fixed width: a translation may need more.
        .frame(minWidth: 440, idealWidth: 440)
    }
}

/// brew uninstall leaves a service loaded and registered, out of sight: the services
/// Nifto stops first, and those an administrator started, which stay loaded, with the command
/// that stops them, to copy. Uninstall and Clean Up say it in the same words.
private struct ServiceStopNote: View {
    /// The formulae whose service is stopped before they go.
    let stopped: [String]
    /// The formulae whose service an administrator started.
    let administrator: [String]

    var body: some View {
        if stopped.count == 1, let name = stopped.first {
            Text("The service of \(name) will be stopped, then \(name) will be uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        } else if !stopped.isEmpty {
            let names = ListFormatter.localizedString(byJoining: stopped)
            Text("The services of \(names) will be stopped, then these formulae will be uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(administrator, id: \.self) { name in
            VStack(alignment: .leading, spacing: 4) {
                Text("An administrator started the service of \(name): it stays loaded. To stop it, run in Terminal:")
                    .fixedSize(horizontal: false, vertical: true)
                CommandToCopy(command: BrewService.administratorStopCommand(name))
            }
        }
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

/// A name, and what it is at the trailing edge. A long name gives way to the detail, which
/// may be a service's state.
private struct PackageLine<Detail: View>: View {
    let name: String
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack {
            Text(verbatim: name).fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            detail.foregroundStyle(.secondary)
                .layoutPriority(1)
        }
        .font(.callout)
    }
}
