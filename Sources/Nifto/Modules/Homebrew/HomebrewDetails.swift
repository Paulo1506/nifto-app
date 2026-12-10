// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The details of what the list selects: Homebrew's overview, one package, or what can be done
/// to several. Actions on a package sit with its details, and on several, in place of them, so
/// each action has one place.
struct HomebrewDetailColumn: View {
    let model: HomebrewModule
    /// Following a name selects that package; the list then shows it.
    @Binding var selection: Set<HomebrewItem>

    var body: some View {
        switch model.detail(for: selection) {
        case .overview:
            HomebrewOverview(model: model)
        case .package(let row):
            PackageDetails(model: model, row: row) { selection = [.package($0.id)] }
                // Another package starts from the top.
                .id(row.id)
        case .packages(let rows):
            SeveralPackages(model: model, rows: rows)
        }
    }
}

/// What can be done to several packages at once. Each button counts only the packages it
/// applies to.
private struct SeveralPackages: View {
    let model: HomebrewModule
    let rows: [HomebrewRow]

    var body: some View {
        let toUpgrade = rows.filter { $0.state == .updateAvailable }
        let toUninstall = rows.filter(\.isInstalled)
        ContentUnavailableView {
            Text("^[\(rows.count) package](inflect: true) selected")
        } description: {
            // A long selection (⌘A) must not push the buttons out of the column.
            Text(verbatim: rows.map(\.package.displayName).formatted(.list(type: .and)))
                .lineLimit(3)
        } actions: {
            HStack {
                Button("Upgrade") { model.upgrade(toUpgrade.map(\.package.ref)) }
                    .disabled(toUpgrade.isEmpty || model.isBusy)
                UninstallButton(model: model, ids: Set(toUninstall.map(\.id)))
            }
        }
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
        .disabled(ids.isEmpty || model.isBusy || model.isPreparingUninstall)
    }
}

private struct PackageDetails: View {
    let model: HomebrewModule
    let row: HomebrewRow
    let show: (BrewPackage) -> Void

    private var package: BrewPackage { row.package }

    var body: some View {
        Form {
            Section { header }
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
        HStack(alignment: .top, spacing: 12) {
            title
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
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
        LabeledContent("State") { StateLabel(row: row) }
        if package.isPinned {
            LabeledContent("Pinned") { Text("Yes") }
        }
        LabeledContent("Version") { Text(verbatim: row.versionText).monospacedDigit() }
        LabeledContent("Type") { Text(row.kindName) }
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

/// Disk space of an installed package, measured when shown and again whenever the package
/// changes (installed, upgraded): the measure walks every file, so it is never stored.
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
        .task(id: package) {
            measure = .measuring
            let bytes = await model.diskUsage(of: package)
            guard !Task.isCancelled else { return }
            measure = bytes.map(Measure.done) ?? .unknown
        }
    }
}
