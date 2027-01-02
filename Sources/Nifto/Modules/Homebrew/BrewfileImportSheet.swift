// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

struct BrewfileImportSheet: View {
    let fileName: String
    @State private var plan: BrewfileImportPlan
    private let onCancel: () -> Void
    private let onInstall: (BrewfileImportPlan) -> Void

    init(
        fileName: String, plan: BrewfileImportPlan, onCancel: @escaping () -> Void,
        onInstall: @escaping (BrewfileImportPlan) -> Void
    ) {
        self.fileName = fileName
        _plan = State(initialValue: plan)
        self.onCancel = onCancel
        self.onInstall = onInstall
    }

    var body: some View {
        ConfirmationSheet {
            Text("Import “\(fileName)”?")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            summary
                .fixedSize(horizontal: false, vertical: true)
            PackagesToInstall(title: Text("Formulae"), packages: plan.formulae)
            PackagesToInstall(title: Text("Casks"), packages: plan.casks)
            SourcesToInclude(sources: plan.sources, selection: $plan.selectedSources)
            AlreadyInstalledPackages(packages: plan.alreadyInstalled)
            LinesNotImported(lines: plan.leftOut)
            OptionsNotImported(options: plan.optionsLeftOut)
            Text("Packages you already have aren't updated, unless a new package needs a newer version.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            if plan.packageCount == 0, plan.newSourceCount > 0 {
                Button("Add ^[\(plan.newSourceCount) Source](inflect: true)") { onInstall(plan) }
            } else {
                Button("Install ^[\(plan.packageCount) Package](inflect: true)") { onInstall(plan) }
                    .disabled(plan.packageCount == 0)
            }
        }
    }

    private var summary: Text {
        let (packages, lines) = (plan.packageCount, plan.lineCount)
        return Text("^[\(packages) package](inflect: true) to install from ^[\(lines) line](inflect: true).")
    }
}

// MARK: Groups

private struct PackagesToInstall: View {
    let title: Text
    let packages: [BrewfileImportPlan.Package]

    var body: some View {
        if !packages.isEmpty {
            BlockTitle(title: title, detail: Text(packages.count, format: .number))
            ImportGroup {
                ForEach(packages, id: \.name) { package in
                    ImportRow(
                        name: BrewPackageRef.shortName(package.name),
                        explanation: package.notes.map(\.text).joined(separator: " · "))
                }
            }
        }
    }
}

private struct SourcesToInclude: View {
    let sources: [BrewfileImportPlan.Source]
    @Binding var selection: Set<String>

    var body: some View {
        if !sources.isEmpty {
            BlockTitle(title: Text("Sources"), detail: Text(sources.count, format: .number))
            ImportGroup {
                ForEach(sources, id: \.name) { source in
                    Toggle(isOn: isIncluded(source.name)) {
                        title(of: source)
                            .fixedSize(horizontal: false, vertical: true)
                        if source.packageCount > 0 {
                            Text(
                                """
                                Installing its packages adds them to Homebrew's trust list: \
                                Homebrew will run their code.
                                """
                            )
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .font(.callout)
                }
            }
        }
    }

    private func title(of source: BrewfileImportPlan.Source) -> Text {
        source.packageCount > 0
            ? Text("Include \(source.name) (^[\(source.packageCount) package](inflect: true))")
            : Text("Include \(source.name)")
    }

    private func isIncluded(_ name: String) -> Binding<Bool> {
        Binding {
            selection.contains(name)
        } set: { isOn in
            if isOn { selection.insert(name) } else { selection.remove(name) }
        }
    }
}

private struct AlreadyInstalledPackages: View {
    let packages: [BrewfileImportPlan.Installed]
    @State private var isExpanded = false

    var body: some View {
        if !packages.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ImportGroup {
                    ForEach(packages.indices, id: \.self) { index in
                        PackageLine(name: packages[index].name) { Text(packages[index].kind.label) }
                            .help(packages[index].name)
                    }
                }
            } label: {
                BlockTitle(title: Text("Already Installed"), detail: Text(packages.count, format: .number))
            }
        }
    }
}

private struct LinesNotImported: View {
    let lines: [BrewfileImportPlan.LeftOut]
    @State private var isExpanded = true

    var body: some View {
        if !lines.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ImportGroup {
                    ForEach(lines.indices, id: \.self) { index in
                        row(lines[index])
                    }
                }
            } label: {
                BlockTitle(title: Text("Not Imported"), detail: Text(lines.count, format: .number))
            }
        }
    }

    private func row(_ line: BrewfileImportPlan.LeftOut) -> ImportRow {
        switch line.subject {
        case .name(let name): ImportRow(name: name, explanation: line.reason.text)
        case .statement(""): ImportRow(name: lineNumber(line), explanation: line.reason.text)
        case .statement(let text): ImportRow(name: text, detail: lineNumber(line), explanation: line.reason.text)
        }
    }

    private func lineNumber(_ line: BrewfileImportPlan.LeftOut) -> String {
        String(localized: "line \(String(line.line))")
    }
}

private struct OptionsNotImported: View {
    let options: [BrewfileImportPlan.OptionLeftOut]

    var body: some View {
        if !options.isEmpty {
            BlockTitle(title: Text("Options Not Imported"))
            ImportGroup {
                ForEach(options, id: \.option) { option in
                    Text("\(option.option) on \(ListFormatter.localizedString(byJoining: option.names))")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: Parts

private struct ImportGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            content
        }
        .packageBoxPadding()
        .packageBoxBackground()
    }
}

private struct ImportRow: View {
    let name: String
    var detail: String?
    let explanation: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            PackageLine(name: name) {
                if let detail { Text(verbatim: detail) }
            }
            .help(name)
            if !explanation.isEmpty {
                Text(verbatim: explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
