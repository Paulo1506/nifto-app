// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// The buttons that remove something, pressed: a button wired to the wrong action looks right on screen.
@MainActor
@Suite("Confirmation buttons", .serialized, .timeLimit(.minutes(1)))
struct ConfirmationButtonsTests {
    /// jq, which nothing needs, and libuv, which node needs.
    private static let script = #"""
        case "$1" in
        --version) echo 'Homebrew 4.6.0' ;;
        info) echo '{"formulae": [\#(BrewScript.formula("jq", installed: true)),
          \#(BrewScript.formula("libuv", installed: true))], "casks": []}' ;;
        outdated) echo '{"formulae": [], "casks": []}' ;;
        uses) if [ "$3 $4" = "--formula libuv" ]; then echo 'node'; fi ;;
        cleanup) if [ "$2" = --dry-run ]; then echo 'Would remove: /cache/jq--1.0.tar.gz (2MB)'; fi ;;
        esac
        """#

    private func uninstalls(_ brew: FakeBrew) -> [String] {
        brew.calls.filter { $0.hasPrefix("uninstall") }
    }

    private func uninstallSheet(_ module: HomebrewModule, _ ids: Set<BrewPackage.ID>) async throws -> PressableView {
        module.prepareUninstall(ids)
        await module.waitUntilIdle()
        return PressableView(UninstallConfirmation(model: module, plan: try #require(module.uninstallPlan)))
    }

    // MARK: Uninstall

    @Test(arguments: [
        ("Cancel", []),
        ("Uninstall All", ["uninstall --formula libuv --ignore-dependencies", "uninstall --formula jq"]),
        ("Keep libuv", ["uninstall --formula jq"]),
    ])
    func aPackageOthersNeed(_ title: String, _ expected: [String]) async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let sheet = try await uninstallSheet(module, ["formula:libuv", "formula:jq"])
        #expect(sheet.buttonTitles == ["Cancel", "Uninstall All", "Keep libuv"])

        try sheet.press(title)
        await module.waitUntilIdle()

        #expect(uninstalls(brew) == expected)
        #expect(module.uninstallPlan == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func nothingToKeepWhenOnlyTheNeededPackageIsChosen() async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)

        let sheet = try await uninstallSheet(module, ["formula:libuv"])

        #expect(sheet.buttonTitles == ["Cancel", "Uninstall All"])
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [("Cancel", []), ("Uninstall", ["uninstall --formula jq"])])
    func aPackageNothingNeeds(_ title: String, _ expected: [String]) async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let sheet = try await uninstallSheet(module, ["formula:jq"])
        #expect(sheet.buttonTitles == ["Cancel", "Uninstall"])

        try sheet.press(title)
        await module.waitUntilIdle()

        #expect(uninstalls(brew) == expected)
        #expect(module.uninstallPlan == nil)
        withExtendedLifetime(brew) {}
    }

    // MARK: Clean up

    private func cleanups(_ brew: FakeBrew) -> [String] {
        brew.calls.filter { $0.hasPrefix("cleanup") && !$0.contains("--dry-run") }
    }

    @Test(arguments: [("Cancel", []), ("Clean Up", ["cleanup"])])
    func cleanUp(_ title: String, _ expected: [String]) async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        var closed = 0
        let sheet = PressableView(CleanupConfirmation(model: module) { closed += 1 })

        try sheet.press(title)
        await module.waitUntilIdle()

        #expect(cleanups(brew) == expected)
        #expect(closed == 1)
        withExtendedLifetime(brew) {}
    }

    @Test func theRedCleanUpButtonCleansUp() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.registered,
            services: #"stop) echo '\#(HomebrewServicesTests.stopped)' > "$STATE" ;;"#,
            extra: """
                autoremove) printf '==> Would autoremove 1 unneeded formula:\\ncolima\\n' ;;
                uninstall|cleanup) ;;
                """)
        let module = await loadedModule(fake.brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        try #require(module.cleanupChoice(pruneAll: false)?.affectsServices == true)

        try PressableView(CleanupConfirmation(model: module) {}).press("Clean Up")
        await module.waitUntilIdle()

        #expect(cleanups(fake.brew) == ["cleanup"])
        #expect(uninstalls(fake.brew) == ["uninstall --formula colima"])
    }

    @Test func onlyTheCacheToEmpty() async throws {
        let brew = try FakeBrew(
            #"""
            case "$*" in
            --version) echo 'Homebrew 4.6.0' ;;
            info*|outdated*) echo '{"formulae": [], "casks": []}' ;;
            cleanup*--prune=all*) echo 'Would remove: /cache/jq--1.0.tar.gz (2MB)' ;;
            esac
            """#)
        let module = await loadedModule(brew)
        module.previewCleanup()
        await module.waitUntilIdle()
        let sheet = PressableView(CleanupConfirmation(model: module) {})
        #expect(try !sheet.isEnabled("Clean Up"))

        try sheet.tick("Also delete all downloaded files in the cache")
        try sheet.press("Clean Up")
        await module.waitUntilIdle()

        #expect(cleanups(brew) == ["cleanup --prune=all"])
        withExtendedLifetime(brew) {}
    }

    // MARK: Remove a source

    private static let acme = BrewTap(
        name: "acme/x", isOfficial: false, isTrusted: false, remote: nil, hasCustomRemote: false,
        formulaNames: [], caskTokens: [], commandCount: 0, path: "")

    @Test(arguments: [("Cancel", []), ("Remove", ["untrust --tap acme/x", "untap acme/x"])])
    func removeASource(_ title: String, _ expected: [String]) async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        module.planRemoval(of: Self.acme)
        await module.waitUntilIdle()
        let removal = try #require(module.sourceRemoval)
        let sheet = PressableView(SourceRemovalConfirmation(model: module, removal: removal))
        #expect(sheet.buttonTitles == ["Cancel", "Remove"])

        try sheet.press(title)
        await module.waitUntilIdle()

        #expect(brew.calls.filter { $0.hasPrefix("untrust") || $0.hasPrefix("untap") } == expected)
        #expect(module.sourceRemoval == nil)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [false, true])
    func onlyASourceNobodyNeedsCanBeRemoved(needed: Bool) async throws {
        let brew = try FakeBrew(Self.script)
        let module = await loadedModule(brew)
        let libuv = try #require(module.installed.first { $0.name == "libuv" })
        let plan = UninstallPlan(
            items: [.init(package: libuv, size: nil)], dependents: needed ? [libuv.id: [.formula("node")]] : [:])
        let removal = SourceRemoval(tap: Self.acme, plan: plan, hidden: [], brewHasTrust: false)

        let sheet = PressableView(SourceRemovalConfirmation(model: module, removal: removal))

        #expect(try sheet.isEnabled("Uninstall and Remove Source") == !needed)
        withExtendedLifetime(brew) {}
    }
}
