// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import SwiftUI

/// What Nifto asks before it trusts, or stops trusting, a source or one of its packages.
struct TrustQuestion: Identifiable {
    enum Act: Equatable {
        case trust(BrewTrustTarget)
        case untrust(BrewTrustTarget)
    }

    let id: String
    let act: Act
    let title: LocalizedStringResource
    /// One paragraph each.
    let messages: [LocalizedStringResource]
    let button: LocalizedStringResource

    /// nil when there is nothing to trust: an official source, a brew that does not ask for trust, a row already
    /// trusted. A source with only some packages trusted can still be trusted whole.
    static func trust(_ row: SourceRow, in sources: TapsStore.Sources) -> Self? {
        guard let subject = Subject(row, in: sources), !subject.list.trusts(subject.target, in: subject.tap)
        else { return nil }
        return trust(subject.target)
    }

    /// For what is known not to be trusted, as the package brew's refusal names.
    static func trust(_ target: BrewTrustTarget) -> Self {
        switch target.kind {
        case .tap:
            return Self(
                id: "trust \(target.name)", act: .trust(target), title: "Trust all packages from \(target.name)?",
                messages: [
                    """
                    This includes all current and future packages from this source. \
                    Homebrew recommends trusting only the packages you use.
                    """
                ],
                button: "Trust Source")
        case .formula, .cask:
            return Self(
                id: "trust \(target.name)", act: .trust(target),
                title: "Trust \(target.shortName) from \(target.tapName)?",
                messages: [
                    """
                    Homebrew will run this package's code when it installs, updates or uses it. \
                    Only trust sources you know.
                    """
                ],
                // Its own key: the table's "Trust" column is a noun, which French says with another word.
                button: LocalizedStringResource("trust.button", defaultValue: "Trust"))
        }
    }

    /// nil when there is nothing to stop. Also for a package trusted through its source: brew would go on trusting
    /// it without its own entry, so only the source's row can stop that.
    ///
    /// `installed`: every package of the list, to name those of a source.
    static func stopTrusting(
        _ row: SourceRow, in sources: TapsStore.Sources, installed: [BrewPackage]
    ) -> Self? {
        guard let subject = Subject(row, in: sources) else { return nil }
        let (tap, target) = (subject.tap, subject.target)
        let messages: [LocalizedStringResource]
        switch target.kind {
        case .tap:
            guard sources.trust(of: tap) != .none else { return nil }
            messages = sourceMessages(
                SourceRows.packages(in: tap, from: installed),
                removesEntries: subject.list.packageEntryCount(of: tap) > 0)
        case .formula, .cask:
            guard !tap.isTrusted, subject.list.hasOwnEntry(target, in: tap) else { return nil }
            messages = [packageMessage(isInstalled: row.isInstalled, isCask: target.kind == .cask)]
        }
        return Self(
            id: "untrust \(target.name)", act: .untrust(target), title: "Stop trusting \(target.shortName)?",
            messages: messages, button: "Stop Trusting")
    }

    /// The source to name under Install, whose package brew adds to its trust list when it installs it. nil when
    /// Nifto says nothing: an official source, a brew that does not ask for trust (it may still add the package to
    /// its list), a package already trusted, or a source Nifto did not read.
    static func installTrusts(_ package: BrewPackageRef, in sources: TapsStore.Sources?) -> String? {
        let kind: BrewTrustTarget.Kind =
            switch package.kind {
            case .formula: .formula
            case .cask: .cask
            }
        guard let sources, let subject = Subject(BrewTrustTarget(kind: kind, name: package.name), in: sources),
            !subject.list.trusts(subject.target, in: subject.tap)
        else { return nil }
        return subject.tap.name
    }

    func perform(on model: HomebrewModule) {
        switch act {
        case .trust(let target): model.trust(target)
        case .untrust(let target): model.untrust(target)
        }
    }

    // MARK: What stops

    private static func packageMessage(isInstalled: Bool, isCask: Bool) -> LocalizedStringResource {
        guard isInstalled else { return "Installing it adds it back to Homebrew's trust list." }
        return isCask
            ? "It stays installed, but Homebrew will not find its updates until you trust it again."
            : "It stays installed, but Homebrew will hide it until you trust it again."
    }

    /// Only what will change: none when nothing is installed from the source, nor trusted one by one.
    /// brew hides the installed formulae of a source it does not trust, but still lists the casks.
    private static func sourceMessages(
        _ packages: [BrewPackage], removesEntries: Bool
    ) -> [LocalizedStringResource] {
        func names(_ kind: BrewPackageKind) -> [String] {
            packages.filter { $0.kind == kind }.map { BrewPackageRef.shortName($0.name) }
        }
        var messages: [LocalizedStringResource] = []
        let formulae = names(.formula)
        if !formulae.isEmpty {
            let joined = ListFormatter.localizedString(byJoining: formulae)
            messages.append("Homebrew will hide ^[\(formulae.count) installed package](inflect: true): \(joined).")
        }
        let casks = names(.cask)
        if !casks.isEmpty {
            messages.append("Homebrew will not find updates for \(ListFormatter.localizedString(byJoining: casks)).")
        }
        if removesEntries { messages.append("Packages you trusted one by one are removed from the list too.") }
        return messages
    }

    /// What a row or a package is about, when brew asks for trust there.
    private struct Subject {
        let tap: BrewTap
        let target: BrewTrustTarget
        let list: BrewTrustList

        init?(_ row: SourceRow, in sources: TapsStore.Sources) {
            let target: BrewTrustTarget? =
                switch row.kind {
                case .source(let tap): BrewTrustTarget(kind: .tap, name: tap.name)
                case .formula(let name): BrewTrustTarget(kind: .formula, name: name)
                case .cask(let name): BrewTrustTarget(kind: .cask, name: name)
                }
            self.init(target, in: sources)
        }

        init?(_ target: BrewTrustTarget?, in sources: TapsStore.Sources) {
            guard sources.requiresTrust, let list = sources.trust, let target,
                let tap = sources.tap(of: target), !tap.isOfficial
            else { return nil }
            self.tap = tap
            self.target = target
            self.list = list
        }
    }
}

/// Asks a trust question. A sheet rather than an alert: an alert's plain button would be its default one, and
/// Return must not answer before the text is read (HIG › Alerts › Buttons).
struct HomebrewTrustConfirmation: View {
    let model: HomebrewModule
    let question: TrustQuestion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ConfirmationSheet {
            Text(question.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(question.messages.indices, id: \.self) { index in
                Text(question.messages[index])
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            // Not the destructive style: the user chose this in the menu.
            Button {
                dismiss()
                question.perform(on: model)
            } label: {
                Text(question.button)
            }
        }
    }
}
