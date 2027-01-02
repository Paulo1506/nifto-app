// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// No button is the default, so Return removes nothing (HIG › Alerts › Buttons).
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
        UninstallNotes(plan: plan)
        PackageBox {
            UninstallLines(plan: plan)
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
                Text("\(Text("No other package needs \(plan.names(plan.checkedSafe)).")) \(reinstall)")
            case .noneChecked:
                reinstall
            }
        guard let freed else { return Text("\(removed) \(rest)") }
        return Text("\(removed) \(freed) \(rest)")
    }

    // MARK: Some are needed by others

    @ViewBuilder
    private var riskyContent: some View {
        UsedByOthers(plan: plan)
        UninstallNotes(plan: plan)
        PackageBox {
            ForEach(plan.dependentNames, id: \.self) { name in
                PackageLine(name: name) { Text("Installed") }
            }
        }
    }

    private var keepTitle: LocalizedStringKey {
        "Keep \(plan.names(plan.needed))"
    }
}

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
                // Here rather than in Settings: the choice is made where it applies.
                Toggle("Also delete all downloaded files in the cache", isOn: $pruneAllCache)
                    .toggleStyle(.checkbox)
            } buttons: {
                // No default button: Return deletes nothing (HIG › Alerts › Buttons).
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                cleanUpButton(choice)
                    .disabled(!choice.canCleanUp)
            }
        }
    }

    /// The user chose to clean up, not to stop a service: the destructive style only when one is stopped or left loaded
    /// (HIG › Alerts › Buttons).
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

private struct CleanupDetails: View {
    let choice: CleanupChoice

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
            BlockTitle(title: filesTitle, detail: preview.freedSpace.map { Text("about \($0)") })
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
            BlockTitle(
                title: Text("Unused dependencies"),
                detail: Text("^[\(choice.unusedNames.count) package](inflect: true)"))
            PackageBox {
                ForEach(choice.unusedNames, id: \.self) { name in
                    PackageLine(name: name) {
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

    private var message: Text {
        guard choice.canCleanUp else {
            if let freed = choice.full?.freedSpace {
                return Text("The cache holds about \(freed) of downloaded files.")
            }
            return Text("The cache holds downloaded files.")
        }
        let reassurance = choice.touchesNothingInUse ? [Text("No package you use is affected.")] : []
        let sentences = choice.parts.map(sentence) + reassurance
        return sentences.dropFirst().reduce(sentences[0]) { Text("\($0) \($1)") }
    }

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
}

// MARK: Shared parts

/// The text block scrolls past 480 pt, so the sheet fits the default 640 pt window (12 old versions, 8 dependencies and
/// two administrator services took 823 pt).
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

struct UsedByOthers: View {
    let plan: UninstallPlan

    var body: some View {
        title
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
        riskyMessage
            .fixedSize(horizontal: false, vertical: true)
    }

    private var title: Text {
        if plan.needed.count == 1, let item = plan.needed.first {
            Text("\(item.package.displayName) is used by other packages")
        } else {
            Text("^[\(plan.needed.count) package](inflect: true) are used by other packages")
        }
    }

    private var riskyMessage: Text {
        let needed = plan.names(plan.needed)
        let others = ListFormatter.localizedString(byJoining: plan.dependentNames)
        let risk = Text("Uninstalling \(needed) may stop \(others) from working.")
        guard !plan.checkedSafe.isEmpty else { return risk }
        // French makes the verb agree with the list: one key for one name, one for several.
        let safe =
            plan.checkedSafe.count == 1
            ? Text("\(plan.names(plan.checkedSafe)) can be uninstalled safely.")
            : Text("\(plan.names(plan.checkedSafe)) can all be uninstalled safely.")
        return Text("\(risk) \(safe)")
    }
}

struct UncheckedNote: View {
    let plan: UninstallPlan

    var body: some View {
        if !plan.unchecked.isEmpty {
            Label {
                Text(verbatim: message)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var message: String {
        let unchecked = String(
            localized: "Nifto could not check whether other packages use \(plan.names(plan.unchecked)).")
        guard plan.brewStillGuardsUnchecked else { return unchecked }
        let refusal =
            plan.unchecked.count == 1
            ? String(localized: "Homebrew refuses to uninstall it if one of them needs it.")
            : String(localized: "Homebrew refuses to uninstall them if one of them needs them.")
        return unchecked + " " + refusal
    }
}

struct UninstallNotes: View {
    let plan: UninstallPlan

    var body: some View {
        pinnedNote
        serviceNote
        UncheckedNote(plan: plan)
    }

    @ViewBuilder
    private var pinnedNote: some View {
        if plan.pinned.count == 1, let item = plan.pinned.first {
            Text("\(item.package.displayName) is pinned: it will be unpinned, then uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        } else if !plan.pinned.isEmpty {
            Text("\(plan.names(plan.pinned)) are pinned: they will be unpinned, then uninstalled.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var serviceNote: ServiceStopNote {
        ServiceStopNote(
            stopped: plan.servicesToStop.map(\.package.displayName),
            administrator: plan.administratorServices.map(\.package.displayName))
    }
}

struct UninstallLines: View {
    let plan: UninstallPlan

    var body: some View {
        ForEach(plan.items) { item in
            PackageLine(name: item.package.displayName) {
                Text("\(item.package.kind.label) · \(sizeText(item.size))")
            }
        }
    }

    private func sizeText(_ size: Int64?) -> String {
        size?.formatted(.byteCount(style: .file)) ?? "—"
    }
}

struct ServiceStopNote: View {
    let stopped: [String]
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

struct BlockTitle: View {
    let title: Text
    var detail: Text?

    var body: some View {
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

struct PackageBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .packageBoxPadding()
        }
        .frame(maxHeight: 180)
        .fixedSize(horizontal: false, vertical: true)
        .packageBoxBackground()
    }
}

extension View {
    func packageBoxPadding() -> some View {
        padding(10).frame(maxWidth: .infinity, alignment: .leading)
    }

    func packageBoxBackground() -> some View {
        background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }
}

struct PackageLine<Detail: View>: View {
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
