// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import SwiftUI

/// What removing a source would do, worked out before asking the user.
struct SourceRemoval: Identifiable {
    let id = UUID()
    let tap: BrewTap
    /// nil when no package of the list comes from the source.
    let plan: UninstallPlan?
    /// Installed formulae of the source that brew refuses to load.
    let hidden: [BrewHiddenPackage]
    /// false only when brew has no `trust` command, not when the sources could not be read.
    let brewHasTrust: Bool

    var hasPackages: Bool { plan != nil || !hidden.isEmpty }

    /// Not while a package from elsewhere needs one of the source's: nothing is forced here.
    var canRemove: Bool { plan?.needed.isEmpty ?? true }

    var servicesToStop: [BrewService] { plan?.servicesToStop(includingNeeded: false) ?? [] }

    /// The packages go first, then what the user trusted in the source, then the source: `brew untrust` reads the
    /// source's address, so the source must still be there.
    func writes() throws -> [BrewWrite] {
        let packages = plan ?? UninstallPlan(items: [], dependents: [:])
        var writes = try packages.writes(includingNeeded: false, hiddenFormulae: hidden.map(\.ref.name))
        if brewHasTrust {
            guard let target = BrewTrustTarget(kind: .tap, name: tap.name) else {
                throw BrewError.invalidInput(tap.name)
            }
            writes.append(.untrust(target))
            if tap.hasCustomRemote { writes.append(try .untrustDefaultAddress(ofSource: tap.name)) }
        }
        writes.append(try .removeSource(tap.name))
        return writes
    }

    /// The hidden formulae of a source, by the name `brew list` gives: `brew uninstall` takes that one.
    static func hidden(in tap: BrewTap, from hidden: [BrewHiddenPackage]) -> [BrewHiddenPackage] {
        hidden.filter { $0.ref.kind == .formula && SourceRows.isPackage($0.ref.name, of: tap) }
    }
}

extension SourceRow {
    /// The source this row can remove: none for a package, nor for an official source. homebrew/core and
    /// homebrew/cask on a mirror may not count as official, but `BrewWrite.removeSource` refuses them too.
    var removableSource: BrewTap? {
        guard case .source(let tap) = kind, !tap.isOfficial, !BrewTapName.isCoreTap(tap.name) else { return nil }
        return tap
    }
}

/// Asks before removing a source, and names the packages that go with it. No default button, as in the other
/// questions; not the destructive style, since the user chose this act (HIG › Alerts › Buttons).
struct SourceRemovalConfirmation: View {
    let model: HomebrewModule
    let removal: SourceRemoval

    var body: some View {
        ConfirmationSheet {
            Text("Remove \(removal.tap.name)?")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if removal.hasPackages {
                packages
            } else {
                Text("You can add it again later.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Cancel", role: .cancel) { model.cancelRemoval() }
                .keyboardShortcut(.cancelAction)
            Button(buttonTitle) { model.remove(removal) }
                .disabled(!removal.canRemove)
        }
    }

    private var buttonTitle: LocalizedStringKey {
        removal.hasPackages ? "Uninstall and Remove Source" : "Remove"
    }

    @ViewBuilder
    private var packages: some View {
        if let plan = removal.plan, !removal.canRemove {
            // Why the button is dimmed, and nothing of what it would do.
            UsedByOthers(plan: plan)
            UncheckedNote(plan: plan)
        } else {
            whatHappens
        }
        PackageBox {
            if let plan = removal.plan { UninstallLines(plan: plan) }
            ForEach(removal.hidden) { package in
                PackageLine(name: BrewPackageRef.shortName(package.ref.name)) { Text("Hidden by Homebrew") }
            }
        }
    }

    @ViewBuilder
    private var whatHappens: some View {
        Text("Its installed packages are uninstalled first.")
            .fixedSize(horizontal: false, vertical: true)
        if let plan = removal.plan { UninstallNotes(plan: plan) }
        if !removal.hidden.isEmpty {
            Text(
                """
                Nifto cannot check the services of the packages hidden by Homebrew, \
                nor whether other packages need them.
                """
            )
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
