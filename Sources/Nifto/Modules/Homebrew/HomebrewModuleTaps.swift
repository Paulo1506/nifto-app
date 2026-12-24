// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// The actions on Homebrew's sources. Each change is checked on the sources read after it: brew's exit code
/// alone does not say that the source is there, or trusted.
extension HomebrewModule {
    /// Reads the sources. When this read finds a change (made in Terminal), reads the packages again too: brew may
    /// now show one it hid, or hide another. Not each time, since that read is the longer one and disables the
    /// buttons meanwhile.
    func readSources() {
        launch { module in
            guard await module.taps.read() else { return }
            module.reload()
        }
    }

    /// `remote`: the git address, nil for the default one on GitHub. A source already there is not an error.
    func addSource(_ name: String, remote: String?) {
        changeSources(
            { [try .addSource(name, remote: remote)] },
            problem: { $0.contains(source: name) ? nil : String(localized: "Homebrew did not add \(name).") })
    }

    func trust(_ target: BrewTrustTarget) {
        changeSources(
            { [.trust(target)] },
            problem: {
                $0.lists(target) ? nil : String(localized: "\(target.shortName) is not in Homebrew's trust list.")
            })
    }

    func untrust(_ target: BrewTrustTarget) {
        changeSources(
            { [.untrust(target)] },
            problem: {
                $0.lists(target) ? String(localized: "\(target.shortName) is still in Homebrew's trust list.") : nil
            })
    }

    // MARK: Removing a source

    /// The uninstall or the removal of a source is being worked out: another question would be a second sheet.
    var isPreparingQuestion: Bool { isPreparingUninstall || isPreparingRemoval }

    /// Works out what goes with the source, then shows it for confirmation (`sourceRemoval`). Nothing is removed yet.
    func planRemoval(of tap: BrewTap) {
        guard !isBusy, !isPreparingQuestion else { return }
        isPreparingRemoval = true
        launch { module in
            defer { module.isPreparingRemoval = false }
            let packages = SourceRows.packages(in: tap, from: module.installed)
            var plan: UninstallPlan?
            if !packages.isEmpty {
                // nil: the module was turned off meanwhile, which is not "no package".
                guard let found = await module.planUninstall(packages) else { return }
                plan = found
            }
            module.sourceRemoval = SourceRemoval(
                tap: tap, plan: plan, hidden: SourceRemoval.hidden(in: tap, from: module.hidden),
                brewHasTrust: module.taps.sources.map { $0.trust != nil } ?? true)
        }
    }

    func cancelRemoval() {
        sourceRemoval = nil
    }

    /// Uninstalls the source's packages, their services stopped first, then removes the source. The first failure
    /// ends it: the source is still there with what is left, and can be removed again.
    func remove(_ removal: SourceRemoval) {
        guard removal.canRemove else { return }
        sourceRemoval = nil
        let name = removal.tap.name
        changeSources(
            onlyIf: { await $0.services.stopBeforeUninstall(removal.servicesToStop) },
            { try removal.writes() },
            problem: { $0.contains(source: name) ? String(localized: "Homebrew did not remove \(name).") : nil })
    }

    // MARK: Running and checking

    /// Runs the commands, once `ready` said they can, then shows in the banner what `problem` finds in the sources
    /// read after them.
    private func changeSources(
        onlyIf ready: @escaping (HomebrewModule) async -> Bool = { _ in true },
        _ commands: @escaping () throws -> [BrewWrite], problem: @escaping (TapsStore.Sources) -> String?
    ) {
        launch { module in
            let writes: [BrewWrite]
            do {
                writes = try commands()
            } catch {
                module.session.report(error)
                return
            }
            guard await ready(module) else { return }
            // Failed or refused: the banner already says so. Stopped: not an error.
            guard case .succeeded? = await module.perform(writes), !Task.isCancelled else { return }
            guard let sources = module.taps.sources else {
                module.session.show(String(localized: "Nifto could not read the sources from Homebrew."))
                return
            }
            if let message = problem(sources) { module.session.show(message) }
        }
    }
}
