// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

struct HomebrewOverviewRow: View {
    let model: HomebrewModule
    let isSelected: Bool
    var hasFocus = false
    let select: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // Stop sits beside this button, not in it: two separate controls.
            Button(action: select) {
                HStack(spacing: 10) {
                    Image(systemName: "mug")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: model.brewVersion.map { "Homebrew \($0)" } ?? "Homebrew")
                            .fontWeight(.semibold)
                        HomebrewActivity(model: model)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if model.session.isRunning {
                BrewStopButton(session: model.session)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .modifier(FixedLineBackground(isSelected: isSelected, hasFocus: hasFocus))
    }
}

private struct HomebrewActivity: View {
    let model: HomebrewModule

    var body: some View {
        if let command = model.session.runningCommand {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(verbatim: command).monospaced().lineLimit(1).truncationMode(.middle)
            }
        } else if model.isUpdatingHomebrew {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Updating Homebrew…").lineLimit(1)
            }
        } else if let date = model.lastUpdate {
            Text("Up to date as of \(date, style: .relative) ago").lineLimit(1)
        } else {
            Text("Never updated")
        }
    }
}

struct HomebrewOverview: View {
    let model: HomebrewModule
    let showServices: ([BrewService]) -> Void
    let showSources: () -> Void

    // Here, not in the note: the note goes when nothing is hidden any more, and would take the open sheet with it.
    @State private var question: TrustQuestion?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HomebrewStateSection(model: model)
                if !model.hidden.isEmpty {
                    HiddenPackagesNote(model: model, ask: { question = $0 }, showSources: showSources)
                }
                HomebrewUpdatesSection(model: model)
                HomebrewServicesSection(model: model, show: showServices)
                HomebrewMaintenanceSection(model: model)
                HomebrewHealthSection(model: model)
            }
            .padding(20)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $question) { HomebrewTrustConfirmation(model: model, question: $0) }
    }
}

private struct HomebrewStateSection: View {
    let model: HomebrewModule

    var body: some View {
        HomebrewSection("Homebrew") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("^[\(model.installed.count) package](inflect: true)")
                    HomebrewActivity(model: model)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Update Homebrew", action: model.updateHomebrew)
                    .fixedSize()
                    .disabled(model.isBusy)
                    .help(Text("Updates Homebrew and its list of available versions, then looks for package updates"))
            }
            .homebrewBox()
        }
    }
}

private struct HomebrewUpdatesSection: View {
    let model: HomebrewModule

    @State private var confirmsUpgradeAll = false

    var body: some View {
        HomebrewSection("Updates") {
            HStack(spacing: 12) {
                Group {
                    if model.updates.areUnreadable {
                        Text("Nifto could not read the list of updates from Homebrew.").foregroundStyle(.secondary)
                    } else if model.upgradable.isEmpty {
                        Text("Everything is up to date").foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("^[\(model.upgradable.count) update](inflect: true) available")
                            Text(verbatim: model.upgradable.map(\.name).joined(separator: ", "))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Upgrade All…") { confirmsUpgradeAll = true }
                    .fixedSize()
                    .disabled(model.upgradable.isEmpty || model.isBusy)
            }
            .homebrewBox()
        }
        .confirmationDialog(Text("Upgrade all packages?"), isPresented: $confirmsUpgradeAll) {
            Button("Upgrade All") { model.upgrade() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("^[\(model.upgradable.count) package](inflect: true) to upgrade. This can take several minutes.")
        }
    }
}

private struct HiddenPackagesNote: View {
    let model: HomebrewModule
    let ask: (TrustQuestion) -> Void
    let showSources: () -> Void
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.hidden) { package in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: package.ref.name).fontWeight(.medium)
                        if let target = package.trustTarget {
                            untrusted(target)
                        } else if let reason = package.reason {
                            Text(verbatim: reason)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                Button("Show Sources", action: showSources)
                    .buttonStyle(.link)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label {
                Text("^[\(model.hidden.count) installed package](inflect: true) hidden by Homebrew")
            } icon: {
                Image(systemName: "eye.slash")
            }
            .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func untrusted(_ target: BrewTrustTarget) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Its source \(target.tapName) is not in Homebrew's trust list.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Trust…") { ask(.trust(target)) }
                .controlSize(.small)
                .fixedSize()
                // One button per package: VoiceOver would read them all the same.
                .accessibilityLabel(Text("Trust \(target.shortName)…"))
                // The uninstall question and a source's removal are sheets too: one at a time.
                .disabled(model.isBusy || model.isPreparingQuestion)
        }
    }
}
