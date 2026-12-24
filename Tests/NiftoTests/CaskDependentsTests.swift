// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Casks that need a formula: `brew uninstall` counts them, so the questions must too.
@MainActor
@Suite("Homebrew casks that need a formula", .serialized, .timeLimit(.minutes(1)))
struct CaskDependentsTests {

    /// acme/tools has the formulae x and y, and the cask viewer, whose app is Acme Viewer; a formula and
    /// a cask of brew's own are both named duo. `uses` answers what brew says for `--cask` (`$3`) and a formula (`$4`).
    private static func script(casks: String, formulae: String = "none) ;;") -> String {
        #"""
        case "$1" in
        --version) echo 'Homebrew 7.0.22' ;;
        info) echo '{"formulae": [
          {"name": "x", "full_name": "acme/tools/x", "desc": "", "homepage": null, "versions": {"stable": "1"},
           "installed": [{"version": "1", "installed_on_request": true}], "outdated": false, "pinned": false},
          {"name": "duo", "full_name": "duo", "desc": "", "homepage": null, "versions": {"stable": "1"},
           "installed": [{"version": "1", "installed_on_request": true}], "outdated": false, "pinned": false},
          {"name": "y", "full_name": "acme/tools/y", "desc": "", "homepage": null, "versions": {"stable": "1"},
           "installed": [{"version": "1", "installed_on_request": true}], "outdated": false, "pinned": false}],
          "casks": [
          {"token": "viewer", "full_token": "acme/tools/viewer", "name": ["Acme Viewer"], "desc": "",
           "homepage": null, "version": "1", "installed": "1", "outdated": false},
          {"token": "duo", "full_token": "duo", "name": ["Duo Desktop"], "desc": "",
           "homepage": null, "version": "1", "installed": "1", "outdated": false}]}' ;;
        outdated) echo '{"formulae": [], "casks": []}' ;;
        uses) if [ "$3" = --cask ]; then case "$4" in
          \#(casks)
          esac; else case "$4" in
          \#(formulae)
          esac; fi ;;
        services) echo '[]' ;;
        tap-info) echo '[{"name": "acme/tools", "official": false, "trusted": true}]' ;;
        trust) echo '{"taps": ["acme/tools"], "formulae": [], "casks": [], "commands": []}' ;;
        config) echo 'HOMEBREW_VERSION: 7.0.22' ;;
        esac
        """#
    }

    private static let source = BrewTap(
        name: "acme/tools", isOfficial: false, isTrusted: true, remote: nil, hasCustomRemote: false,
        formulaNames: [], caskTokens: [], commandCount: 0, path: "")

    private func uninstalls(_ brew: FakeBrew) -> [String] {
        brew.calls.filter { $0.hasPrefix("uninstall") || $0.hasPrefix("untap") }
    }

    @Test func aCaskOutsideTheSelectionNeedsTheFormula() async throws {
        let brew = try FakeBrew(Self.script(casks: "acme/tools/y) echo acme/tools/viewer ;;"))
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:acme/tools/x", "formula:acme/tools/y"])
        await module.waitUntilIdle()

        let plan = try #require(module.uninstallPlan)
        #expect(plan.needed.map(\.package.name) == ["acme/tools/y"])
        #expect(plan.dependentNames == ["Acme Viewer"])
        module.confirmUninstall(includingNeeded: false)
        await module.waitUntilIdle()
        #expect(uninstalls(brew) == ["uninstall --formula acme/tools/x"])
        withExtendedLifetime(brew) {}
    }

    /// The cask duo is not the selected formula duo: it stays, and needs it.
    @Test func aCaskNamedLikeTheFormulaIsAnotherPackage() async throws {
        let brew = try FakeBrew(Self.script(casks: "duo) echo duo ;;"))
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:duo"])
        await module.waitUntilIdle()

        #expect(module.uninstallPlan?.needed.map(\.package.name) == ["duo"])
        #expect(module.uninstallPlan?.dependentNames == ["Duo Desktop"])
        withExtendedLifetime(brew) {}
    }

    @Test func aCaskOutsideTheSourceBlocksItsRemoval() async throws {
        let brew = try FakeBrew(Self.script(casks: "acme/tools/y) echo duo ;;"))
        let module = await loadedModule(brew)
        module.planRemoval(of: Self.source)
        await module.waitUntilIdle()

        let removal = try #require(module.sourceRemoval)
        #expect(!removal.canRemove)
        module.remove(removal)
        await module.waitUntilIdle()
        #expect(uninstalls(brew).isEmpty)
        withExtendedLifetime(brew) {}
    }

    /// The source's own cask goes too, before the formula it needs.
    @Test func aCaskOfTheSameSourceDoesNotBlockItsRemoval() async throws {
        let brew = try FakeBrew(Self.script(casks: "acme/tools/y) echo acme/tools/viewer ;;"))
        let module = await loadedModule(brew)
        module.planRemoval(of: Self.source)
        await module.waitUntilIdle()

        let removal = try #require(module.sourceRemoval)
        #expect(removal.canRemove)
        module.remove(removal)
        await module.waitUntilIdle()
        #expect(
            uninstalls(brew) == [
                "uninstall --cask acme/tools/viewer", "uninstall --formula acme/tools/x acme/tools/y",
                "untap acme/tools",
            ])
        withExtendedLifetime(brew) {}
    }

    /// brew cannot read the casks when one needs a formula of an untrusted source: what it said of the
    /// formulae still counts, so a source something needs is not offered for removal.
    @Test func aFailedCaskReadKeepsTheFormulaeFound() async throws {
        let brew = try FakeBrew(Self.script(casks: "acme/tools/y) exit 1 ;;", formulae: "acme/tools/y) echo duo ;;"))
        let module = await loadedModule(brew)
        module.planRemoval(of: Self.source)
        await module.waitUntilIdle()

        let removal = try #require(module.sourceRemoval)
        #expect(!removal.canRemove)
        #expect(removal.plan?.dependentNames == ["duo"])
        #expect(removal.plan?.unchecked.map(\.package.name) == ["acme/tools/y"])
        #expect(removal.plan?.brewStillGuardsUnchecked == false)
        withExtendedLifetime(brew) {}
    }

    /// "Uninstall All" forces the needed one: brew's refusal cannot be promised for both.
    @Test func oneForcedPackageIsEnoughToPromiseNoRefusal() {
        let needed = Self.formula("a")
        let other = Self.formula("b")
        func guards(_ dependents: [BrewPackage.ID: [UninstallPlan.Dependent]]) -> Bool {
            UninstallPlan(
                items: [.init(package: needed, size: 1), .init(package: other, size: 1)], dependents: dependents,
                unchecked: [needed.id, other.id]
            ).brewStillGuardsUnchecked
        }

        #expect(!guards([needed.id: [.formula("node")]]))
        #expect(guards([:]))
    }

    private static func formula(_ name: String) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
    }

    /// Without the casks, nobody knows whether one needs the formula: it is not called safe, nor forced.
    @Test func aFailedCaskReadLeavesTheFormulaUnchecked() async throws {
        let brew = try FakeBrew(Self.script(casks: "acme/tools/x) exit 1 ;;"))
        let module = await loadedModule(brew)
        module.prepareUninstall(["formula:acme/tools/x"])
        await module.waitUntilIdle()

        #expect(module.uninstallPlan?.unchecked.map(\.package.name) == ["acme/tools/x"])
        #expect(module.uninstallPlan?.safetyClaim == .noneChecked)
        #expect(module.uninstallPlan?.brewStillGuardsUnchecked == true)
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()
        #expect(uninstalls(brew) == ["uninstall --formula acme/tools/x"])
        withExtendedLifetime(brew) {}
    }
}
