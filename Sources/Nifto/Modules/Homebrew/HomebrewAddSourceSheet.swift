// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// Asks for a source's name and, outside GitHub, its address. It closes when the command starts, so that Stop, on
/// the Homebrew line, stays reachable.
struct HomebrewAddSourceSheet: View {
    let model: HomebrewModule
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var address = ""
    @State private var showsOtherLocation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add Source…").font(.headline)
                explanation
                nameField
                otherLocation
            }
            SheetButtons {
                Button("Cancel", role: .cancel) { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(accepted == nil || model.isBusy)
            }
            .padding(.top, 14)
        }
        .padding(20)
        // Not a fixed width: a translation may need more.
        .frame(minWidth: 440, idealWidth: 440)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Adding a source downloads its list of packages.")
            if requiresTrust { Text("Nothing from it runs until you trust a package.") }
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Source") {
                TextField("Source", text: $name, prompt: Text("user/repo"))
                    .labelsHidden()
            }
            if let nameReason { SourceProblemText(reason: nameReason) }
        }
    }

    private var otherLocation: some View {
        VStack(alignment: .leading, spacing: 4) {
            DisclosureGroup("Other Location", isExpanded: $showsOtherLocation) {
                LabeledContent("Address") {
                    TextField("Address", text: $address)
                        .labelsHidden()
                }
                .padding(.top, 4)
            }
            // Outside the group: a hidden address still counts.
            if let addressReason { SourceProblemText(reason: addressReason) }
        }
    }

    // MARK: What was typed

    private var result: Result<AddSourceCheck.Accepted, AddSourceCheck.Problem> {
        AddSourceCheck.check(name: name, address: address) { model.taps.sources?.contains(source: $0) ?? false }
    }

    private var accepted: AddSourceCheck.Accepted? { try? result.get() }

    private var problem: AddSourceCheck.Problem? {
        if case .failure(let problem) = result { problem } else { nil }
    }

    /// Nothing before the first character.
    private var nameReason: String? {
        guard !name.isEmpty else { return nil }
        return switch problem {
        case .invalidName: String(localized: "Enter a name like user/repo.")
        case .coreSource: String(localized: "Homebrew already uses this source.")
        case .retired: String(localized: "Homebrew no longer provides this source.")
        case .alreadyAdded: String(localized: "Already added.")
        case .credentialsInAddress, .queryInAddress, .invalidAddress, nil: nil
        }
    }

    private var addressReason: String? {
        switch problem {
        case .credentialsInAddress:
            String(
                localized: """
                    Remove the user name or token from the address. \
                    Private sources use an SSH key or Git's credential helper.
                    """)
        case .queryInAddress:
            String(
                localized: """
                    Remove the “?” and everything after it from the address. \
                    Private sources use an SSH key or Git's credential helper.
                    """)
        case .invalidAddress: String(localized: "Enter an address like https://host/user/repo.git.")
        case .invalidName, .coreSource, .retired, .alreadyAdded, nil: nil
        }
    }

    /// Sources not read: brew's own default, which is to require it.
    private var requiresTrust: Bool {
        model.taps.sources?.requiresTrust ?? true
    }

    private func add() {
        guard let accepted else { return }
        model.addSource(accepted.name, remote: accepted.remote)
        isPresented = false
    }
}

/// Why the source cannot be added yet.
private struct SourceProblemText: View {
    let reason: String

    var body: some View {
        // Verbatim: a localized key is read as Markdown, which would make its address a link.
        Text(verbatim: reason)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
