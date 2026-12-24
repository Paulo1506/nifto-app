// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The details of what the list selects: Homebrew's overview, its sources, one package, or what
/// can be done to several. Actions on a package sit with its details, and on several, in place of
/// them, so each action has one place.
struct HomebrewDetailColumn: View {
    let model: HomebrewModule
    /// Following a name selects that package; the list then shows it.
    @Binding var selection: Set<HomebrewItem>
    /// Chooses the Services filter with these services selected (the overview's Show).
    let showServices: ([BrewService]) -> Void

    /// The Sources table's selection and open rows. A source followed from a package waits here until the sources
    /// are read; the table then drops it if it is gone.
    @State private var sourceSelection: Set<SourceRow.ID> = []
    @State private var expandedSources: Set<SourceRow.ID> = []

    var body: some View {
        switch model.detail(for: selection) {
        case .overview:
            HomebrewOverview(model: model, showServices: showServices, showSources: { selection = [.sources] })
        case .sources:
            HomebrewSourcesView(model: model, selection: $sourceSelection, expanded: $expandedSources) {
                selection = [.package($0)]
            }
            // Coming back to the Sources line starts afresh, also when the source followed was never read.
            .onDisappear {
                sourceSelection = []
                expandedSources = []
            }
        case .package(let row):
            PackageDetails(model: model, row: row, show: { selection = [.package($0.id)] }, showSource: showSource)
                // Another package starts from the top.
                .id(row.id)
        case .packages(let rows):
            SeveralPackages(model: model, rows: rows)
        }
    }

    /// Selects the Sources line, with this source selected and open in the table.
    private func showSource(_ name: String) {
        let id = SourceRows.id(ofSource: name)
        sourceSelection = [id]
        expandedSources = [id]
        selection = [.sources]
    }
}

/// What can be done to several packages at once. Each button counts only the packages it
/// applies to.
private struct SeveralPackages: View {
    let model: HomebrewModule
    let rows: [HomebrewRow]

    var body: some View {
        ContentUnavailableView {
            Text("^[\(rows.count) package](inflect: true) selected")
        } description: {
            // A long selection (⌘A) must not push the buttons out of the column.
            Text(verbatim: rows.map(\.package.displayName).formatted(.list(type: .and)))
                .lineLimit(3)
        } actions: {
            // The actions view gives each button the same width, which cut "Upgrade" and
            // "Uninstall…" at the default window size. Natural widths on one
            // line when they fit, else on two: the package actions, then the pin.
            VStack {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        upgrade
                        pin
                        unpin
                        uninstall
                    }
                    .fixedSize()
                    VStack {
                        HStack {
                            upgrade
                            uninstall
                        }
                        HStack {
                            pin
                            unpin
                        }
                    }
                    .fixedSize()
                }
                // Only when a selected formula has a service Nifto controls: the two buttons
                // would otherwise always be dimmed, with nothing to say why.
                if rows.contains(where: { $0.service.map(BrewServiceControl.controls) ?? false }) {
                    HStack {
                        startServices
                        stopServices
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var upgrade: some View {
        let toUpgrade = rows.filter { $0.state == .updateAvailable }
        return Button("Upgrade") { model.upgrade(toUpgrade.map(\.package.ref)) }
            .disabled(toUpgrade.isEmpty || model.isBusy)
    }

    // Also in the context menu; here too, so no command lives only there (HIG Context menus:
    // "Always make context menu items available in the main interface, too"). Like Upgrade,
    // each acts on the packages it applies to and is dimmed when there are none.
    private var pin: some View {
        Button("Pin") { model.pin(rows.toPin.map(\.package.ref)) }
            .disabled(rows.toPin.isEmpty || model.isBusy)
    }

    private var unpin: some View {
        Button("Unpin") { model.unpin(rows.toUnpin.map(\.package.ref)) }
            .disabled(rows.toUnpin.isEmpty || model.isBusy)
    }

    private var uninstall: some View {
        UninstallButton(model: model, ids: Set(rows.filter(\.isInstalled).map(\.id)))
    }

    private var startServices: some View {
        let toStart = rows.compactMap(\.service).filter(BrewServiceControl.start.applies)
        return Button("Start Services") { model.control(.start, toStart) }
            .disabled(toStart.isEmpty || model.isBusy)
    }

    private var stopServices: some View {
        let toStop = rows.compactMap(\.service).filter(BrewServiceControl.stop.applies)
        return Button("Stop Services") { model.control(.stop, toStop) }
            .disabled(toStop.isEmpty || model.isBusy)
    }
}

/// Uninstall…: first works out what else would go, which takes a moment, then asks.
private struct UninstallButton: View {
    let model: HomebrewModule
    let ids: Set<HomebrewRow.ID>

    var body: some View {
        Button {
            model.prepareUninstall(ids)
        } label: {
            HStack(spacing: 6) {
                if model.isPreparingUninstall { ProgressView().controlSize(.small) }
                Text("Uninstall…")
            }
        }
        .disabled(ids.isEmpty || model.isBusy || model.isPreparingQuestion)
    }
}

private struct PackageDetails: View {
    let model: HomebrewModule
    let row: HomebrewRow
    let show: (BrewPackage) -> Void
    let showSource: (String) -> Void

    private var package: BrewPackage { row.package }

    @ViewBuilder
    private var stateRows: some View {
        LabeledContent("State") { StateLabel(row: row, placement: .details) }
        if row.isInstalled { PinToggle(model: model, row: row) }
    }

    var body: some View {
        Form {
            Section { header }
            // A footer with nothing in it still takes its space: only one with a note gets one.
            let note = PinNote(row: row, isUsedByOthers: !(model.dependents[package.name] ?? []).isEmpty)
            if note.isEmpty {
                Section { stateRows }
            } else {
                Section {
                    stateRows
                } footer: {
                    note
                }
            }
            if let service = row.service {
                ServiceSection(model: model, row: row, service: service)
            }
            Section { facts }
            dependencies
            if let caveats = package.details.caveats {
                Section("Install Notes") {
                    Text(verbatim: caveats)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                title
                    .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
            // Under the row, not in the actions: their fixed size would keep it on one line.
            if row.state == .notInstalled,
                let source = TrustQuestion.installTrusts(package.ref, in: model.taps.sources)
            {
                Text("Installing it adds this package from \(source) to Homebrew's trust list.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The default action is the one the state calls for: upgrade a package that has an update,
    /// install one that is not.
    @ViewBuilder
    private var actions: some View {
        HStack {
            switch row.state {
            case .updateAvailable:
                Button("Upgrade") { model.upgrade([package.ref]) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
            case .notInstalled:
                Button("Install") { model.install(package.ref) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
            case .installed, .dependency:
                EmptyView()
            }
            if row.isInstalled {
                UninstallButton(model: model, ids: [row.id])
            }
        }
        .fixedSize()
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: package.displayName)
                .font(.title3.weight(.semibold))
            if package.name != package.displayName {
                Text(verbatim: package.name)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let summary = package.summary {
                Text(verbatim: summary)
                    .foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var facts: some View {
        LabeledContent("Version") { Text(verbatim: row.versionText).monospacedDigit() }
        LabeledContent("Type") { Text(row.package.kind.label) }
        if let source = SourceRows.source(ofPackage: package.name) {
            LabeledContent("Source") {
                Button {
                    showSource(source)
                } label: {
                    Text(verbatim: source)
                }
                .buttonStyle(.link)
                .accessibilityLabel(Text("Show \(source)"))
            }
        }
        if let license = package.details.license {
            LabeledContent("License") { Text(verbatim: license) }
        }
        if row.isInstalled {
            if let date = package.details.installedAt {
                LabeledContent("Installed On") { Text(date, format: .dateTime.day().month().year()) }
            }
            PackageSize(model: model, package: package)
        }
        if let homepage = package.homepage {
            LabeledContent("Website") {
                Link(destination: homepage) { Text(verbatim: homepage.host() ?? homepage.absoluteString) }
            }
        }
    }

    @ViewBuilder
    private var dependencies: some View {
        let needs = package.details.dependencies
        if !needs.isEmpty {
            Section {
                names(needs)
            } header: {
                Text("Depends On: \(needs.count)")
            }
        }
        if row.isInstalled, let users = model.dependents[package.name], !users.isEmpty {
            Section {
                names(users)
            } header: {
                Text("Used By: \(users.count)")
            } footer: {
                // brew also counts the packages that need it through another one, and those it hides.
                Text("Homebrew checks again before uninstalling.")
            }
        }
    }

    /// Package names. An installed one is a button that selects it, so the user can follow
    /// the chain; the others are plain text.
    private func names(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            if let target = model.dependencyLookup.package(named: name) {
                Button {
                    show(target)
                } label: {
                    Text(verbatim: target.displayName)
                }
                .buttonStyle(.link)
                .accessibilityLabel(Text("Show \(target.displayName)"))
            } else {
                Text(verbatim: name)
            }
        }
    }
}

/// Pinning is a state of the package, so it is a checkbox with its details, like Finder's
/// "Locked" (HIG Toggles, macOS: "To present a single setting that can be on or off, prefer a
/// checkbox"). It shows brew's state: checking it runs `brew pin`, and the box follows once
/// the list is read again.
private struct PinToggle: View {
    let model: HomebrewModule
    let row: HomebrewRow

    var body: some View {
        Toggle(
            "Keep this version (pinned)",
            isOn: Binding(
                get: { row.package.isPinned },
                set: { pinned in
                    let refs = [row.package.ref]
                    if pinned { model.pin(refs) } else { model.unpin(refs) }
                })
        )
        .toggleStyle(.checkbox)
        .disabled(model.isBusy)
    }
}

/// What the pin holds back, under the checkbox: the update brew skips; for an app that updates
/// itself, that the pin only stops Homebrew; for a package others use, that they may need a
/// newer version. Both warnings come from `brew pin --help`; brew refuses to install a package
/// whose pinned dependency is outdated ("You must `brew unpin`…", formula_installer.rb).
private struct PinNote: View {
    let row: HomebrewRow
    let isUsedByOthers: Bool

    private var skipsAVersion: Bool { row.skippedVersion != nil }
    private var updatesItself: Bool { row.isInstalled && row.package.details.updatesItself }
    private var warnsUsers: Bool { row.isInstalled && isUsedByOthers }

    /// Nothing to say: the details then give the section no footer.
    var isEmpty: Bool { !skipsAVersion && !updatesItself && !warnsUsers }

    var body: some View {
        let name = row.package.displayName
        VStack(alignment: .leading, spacing: 4) {
            if let skipped = row.skippedVersion {
                Text("Version \(skipped) is available. Homebrew will not upgrade \(name) while this is checked.")
            }
            if updatesItself {
                Text("This app updates itself: pinning it only stops Homebrew from upgrading it.")
            }
            if warnsUsers {
                Text("Packages that use it may fail to install or upgrade if they need a newer version.")
            }
        }
    }
}

/// Disk space of an installed package, measured when shown and again when its installed
/// version changes (upgraded): the measure walks every file, so it is never stored.
private struct PackageSize: View {
    let model: HomebrewModule
    let package: BrewPackage

    private enum Measure: Equatable {
        case measuring
        case done(Int64)
        case unknown
    }

    @State private var measure = Measure.measuring

    var body: some View {
        LabeledContent("Size") {
            switch measure {
            case .measuring: ProgressView().controlSize(.small)
            case .done(let bytes): Text(bytes, format: .byteCount(style: .file))
            case .unknown: Text("Unknown")
            }
        }
        // Not on a pin: the files do not change, and a large app takes a while to walk.
        .task(id: "\(package.id) \(package.installedVersion)") {
            measure = .measuring
            let bytes = await model.diskUsage(of: package)
            guard !Task.isCancelled else { return }
            measure = bytes.map(Measure.done) ?? .unknown
        }
    }
}
