// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Removing a source: which commands run, in which order, and what stops them.
@MainActor
@Suite("Homebrew source removal", .serialized, .timeLimit(.minutes(1)))
struct SourceRemovalTests {

    // MARK: Fixtures

    private static func tap(_ name: String, remote: String? = nil) -> BrewTap {
        BrewTap(
            name: name, isOfficial: false, isTrusted: false, remote: remote, hasCustomRemote: remote != nil,
            formulaNames: [], caskTokens: [], commandCount: 0, path: "")
    }

    private static func formula(_ name: String, pinned: Bool = false) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: BrewPackageRef.shortName(name), summary: nil,
            installedVersion: "1", latestVersion: nil, isPinned: pinned, installedOnRequest: true, homepage: nil)
    }

    private static func hidden(_ name: String, _ kind: BrewPackageKind = .formula) -> BrewHiddenPackage {
        BrewHiddenPackage(ref: BrewPackageRef(name: name, kind: kind), reason: nil)
    }

    private static func removal(
        _ tap: BrewTap, plan: UninstallPlan? = nil, hidden: [BrewHiddenPackage] = [], brewHasTrust: Bool = true
    ) -> SourceRemoval {
        SourceRemoval(tap: tap, plan: plan, hidden: hidden, brewHasTrust: brewHasTrust)
    }

    private static let sentry = tap("getsentry/tools")
    private static let onGitLab = tap("acme/x", remote: "https://gitlab.com/acme/homebrew-x.git")

    private static func service(loaded: Bool) -> String {
        #"[{"name": "sentry-cli", "status": "\#(loaded ? "started" : "none")", "loaded": \#(loaded), "#
            + #""registered": \#(loaded), "running": \#(loaded), "pid": \#(loaded ? "812" : "null"), "#
            + #""exit_code": null, "user": null, "log_path": null, "error_log_path": null}]"#
    }

    /// A module that read the packages and the sources, as when the table shows.
    private func loaded(_ brew: FakeBrew) async -> HomebrewModule {
        let module = await loadedModule(brew)
        module.readSources()
        await module.waitUntilIdle()
        return module
    }

    /// The commands that change something, in the order they ran.
    private func changes(_ brew: FakeBrew) -> [String] {
        brew.calls.filter { call in ["unpin", "uninstall", "untrust", "untap"].contains { call.hasPrefix($0 + " ") } }
    }

    // MARK: The commands

    @Test func removingAnEmptySourceUntrustsThenUntaps() throws {
        #expect(
            try Self.removal(Self.tap("acme/tap")).writes().map(\.arguments)
                == [["untrust", "--tap", "acme/tap"], ["untap", "acme/tap"]])
    }

    @Test func withoutTheTrustCommandOnlyUntap() throws {
        #expect(
            try Self.removal(Self.tap("acme/tap"), brewHasTrust: false).writes().map(\.arguments)
                == [["untap", "acme/tap"]])
        #expect(
            try Self.removal(Self.onGitLab, brewHasTrust: false).writes().map(\.arguments) == [["untap", "acme/x"]])
    }

    @Test func installedPackagesGoFirst() throws {
        let cli = Self.formula("getsentry/tools/sentry-cli", pinned: true)
        let plan = UninstallPlan(items: [.init(package: cli, size: 10)], dependents: [:])
        let removal = Self.removal(Self.sentry, plan: plan, hidden: [Self.hidden("getsentry/tools/sentry-wizard")])

        #expect(
            try removal.writes().map(\.arguments) == [
                ["unpin", "--formula", "getsentry/tools/sentry-cli"],
                ["uninstall", "--formula", "getsentry/tools/sentry-cli", "getsentry/tools/sentry-wizard"],
                ["untrust", "--tap", "getsentry/tools"],
                ["untap", "getsentry/tools"],
            ])
    }

    @Test func aSourceWithOnlyHiddenPackagesUninstallsThem() throws {
        let removal = Self.removal(Self.sentry, hidden: [Self.hidden("getsentry/tools/sentry-wizard")])
        #expect(
            try removal.writes().first?.arguments == ["uninstall", "--formula", "getsentry/tools/sentry-wizard"])
    }

    @Test func aBlockedRemovalRunsNothing() async throws {
        let brew = try InstalledBrew()
        let module = await loaded(brew.fake)
        let cli = Self.formula("getsentry/tools/sentry-cli")
        module.remove(
            Self.removal(
                Self.sentry,
                plan: UninstallPlan(items: [.init(package: cli, size: 1)], dependents: [cli.id: [.formula("x")]])))
        await module.waitUntilIdle()
        #expect(changes(brew.fake).isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func aPackageNeededElsewhereBlocksRemoval() {
        let cli = Self.formula("getsentry/tools/sentry-cli")
        let needed = UninstallPlan(items: [.init(package: cli, size: 10)], dependents: [cli.id: [.formula("other")]])
        let free = UninstallPlan(items: [.init(package: cli, size: 10)], dependents: [:])

        #expect(!Self.removal(Self.sentry, plan: needed).canRemove)
        #expect(Self.removal(Self.sentry, plan: free).canRemove)
        #expect(Self.removal(Self.sentry).canRemove)
    }

    @Test func onlyTheSourcesPackagesAreTaken() {
        let hidden =
            ["getsentry/tools/sentry-wizard", "GetSentry/tools/other", "acme/tap/other", "sentry"].map {
                Self.hidden($0)
            }
            // Only formulae: the names go to `brew uninstall --formula`.
            + [Self.hidden("getsentry/tools/app", .cask)]

        #expect(
            SourceRemoval.hidden(in: Self.sentry, from: hidden).map(\.ref.name)
                == ["getsentry/tools/sentry-wizard", "GetSentry/tools/other"])
    }

    @Test func aSourceOnAnotherAddressIsUntrustedTwice() throws {
        #expect(
            try Self.removal(Self.onGitLab).writes().map(\.arguments) == [
                ["untrust", "--tap", "acme/x"],
                ["untrust", "--tap", "https://github.com/acme/homebrew-x"],
                ["untap", "acme/x"],
            ])
    }

    @Test func onlyAThirdPartySourceCanBeRemoved() throws {
        func row(_ name: String, isOfficial: Bool = false) throws -> SourceRow {
            let tap = BrewTap(
                name: name, isOfficial: isOfficial, isTrusted: false, remote: "https://mirror.example/x.git",
                hasCustomRemote: true, formulaNames: ["\(name)/tool"], caskTokens: [], commandCount: 0, path: "")
            let sources = TapsStore.Sources(taps: [tap], trust: nil, settings: .none, hasTwoTrustLists: false)
            return try #require(SourceRows.rows(sources, installed: [], hidden: []).first)
        }
        let acme = try row("acme/tap")

        #expect(acme.removableSource?.name == "acme/tap")
        #expect(try #require(acme.children?.first).removableSource == nil)
        #expect(try row("homebrew/services", isOfficial: true).removableSource == nil)
        #expect(try row("homebrew/core").removableSource == nil)
        #expect(try row("homebrew/cask").removableSource == nil)
    }

    // MARK: On the module

    @Test func aFailureStopsTheChain() async throws {
        let brew = try InstalledBrew()
        let module = await loaded(brew.fake)
        try brew.write("uninstall.fails")
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        module.remove(try #require(module.sourceRemoval))
        await module.waitUntilIdle()

        #expect(changes(brew.fake) == ["uninstall --formula getsentry/tools/sentry-cli"])
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 2)
        #expect(module.sourceRemoval == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func servicesStopBeforeTheUninstall() async throws {
        let brew = try InstalledBrew(service: Self.service(loaded: true))
        try brew.write("stopped", Self.service(loaded: false))
        let module = await loaded(brew.fake)
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        module.remove(try #require(module.sourceRemoval))
        await module.waitUntilIdle()

        let calls = brew.fake.calls
        let stop = try #require(calls.firstIndex(of: "services stop --max-wait=30 sentry-cli"))
        let uninstall = try #require(calls.firstIndex(of: "uninstall --formula getsentry/tools/sentry-cli"))
        #expect(stop < uninstall)
        withExtendedLifetime(brew) {}
    }

    @Test func untrustRunsWheneverBrewHasTheCommand() async throws {
        let address = "https://gitlab.com/acme/homebrew-x.git"
        let all = ["untrust --tap acme/x", "untrust --tap https://github.com/acme/homebrew-x", "untap acme/x"]

        func commands(_ prepare: (SourcesBrew) throws -> Void) async throws -> [String] {
            let brew = try SourcesBrew()
            try brew.answer("taps", SourcesBrew.tap("acme/x", #""remote": "\#(address)", "custom_remote": true"#))
            try prepare(brew)
            let module = await loaded(brew.fake)
            module.planRemoval(of: Self.onGitLab)
            await module.waitUntilIdle()
            module.remove(try #require(module.sourceRemoval))
            await module.waitUntilIdle()
            return changes(brew.fake)
        }

        let command = #"{"taps": [], "formulae": [], "casks": [], "commands": ["\#(address)/y"]}"#
        #expect(try await commands { try $0.answer("trust", command) } == all)
        #expect(try await commands { try $0.fail("trust", "Error: Unknown command: brew trust") } == ["untap acme/x"])
        #expect(try await commands { try $0.fail("trust", "Error: boom") } == all)
    }

    @Test func removingASourceSearchesBrewAgain() async throws {
        let brew = try SourcesBrew()
        let module = await loaded(brew.fake)
        module.search("foo")
        await module.waitUntilIdle()
        try #require(brew.fake.calls.count { $0 == "search --formula foo" } == 1)
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        module.remove(try #require(module.sourceRemoval))
        await module.waitUntilIdle()

        #expect(brew.fake.calls.count { $0 == "search --formula foo" } == 2)
        withExtendedLifetime(brew) {}
    }

    @Test func aRemovalThatDidNotTakeSaysSo() async throws {
        let brew = try SourcesBrew()
        let module = await loaded(brew.fake)
        module.remove(Self.removal(Self.sentry))
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == "Homebrew did not remove getsentry/tools.")

        try brew.answerAfterCommand("taps", "[]")
        module.remove(Self.removal(Self.sentry))
        await module.waitUntilIdle()
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aServiceThatStaysLoadedKeepsTheSource() async throws {
        let brew = try InstalledBrew(service: Self.service(loaded: true))
        let module = await loaded(brew.fake)
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        module.remove(try #require(module.sourceRemoval))
        await module.waitUntilIdle()

        #expect(brew.fake.calls.contains("services stop --max-wait=30 sentry-cli"))
        #expect(changes(brew.fake).isEmpty)
        #expect(module.session.errorMessage?.hasPrefix("The service of sentry-cli did not change.") == true)
        withExtendedLifetime(brew) {}
    }

    @Test func aStoppedRemovalCanGoOn() async throws {
        let brew = try InstalledBrew()
        let module = await loaded(brew.fake)
        let cli = "uninstall --formula getsentry/tools/sentry-cli"
        try brew.write("hold.uninstall")
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        module.remove(try #require(module.sourceRemoval))
        try #require(try await waitUntil { brew.fake.calls.contains(cli) })
        module.session.cancel()
        await module.waitUntilIdle()

        #expect(changes(brew.fake) == [cli])
        #expect(module.session.errorMessage == nil)
        #expect(brew.fake.calls.count { $0.hasPrefix("tap-info") } == 2)

        try brew.remove("hold.uninstall")
        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()
        module.remove(try #require(module.sourceRemoval))
        await module.waitUntilIdle()
        #expect(changes(brew.fake) == [cli, cli, "untrust --tap getsentry/tools", "untap getsentry/tools"])
        withExtendedLifetime(brew) {}
    }

    @Test func thePlanNamesInstalledAndHiddenPackages() async throws {
        let brew = try InstalledBrew()
        try brew.write("hides")
        let module = await loaded(brew.fake)

        module.planRemoval(of: Self.sentry)
        await module.waitUntilIdle()

        let removal = try #require(module.sourceRemoval)
        #expect(removal.plan?.items.map(\.package.name) == ["getsentry/tools/sentry-cli"])
        #expect(removal.hidden.map(\.ref.name) == ["getsentry/tools/sentry-wizard"])
        #expect(!module.isPreparingRemoval)
        module.cancelRemoval()
        #expect(module.sourceRemoval == nil)

        module.planRemoval(of: Self.tap("acme/tap"))
        await module.waitUntilIdle()
        #expect(module.sourceRemoval != nil)
        #expect(module.sourceRemoval?.plan == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func aModuleTurnedOffWhilePlanningAsksNothing() async throws {
        let brew = try InstalledBrew()
        let module = await loaded(brew.fake)
        try brew.write("hold.uses")

        module.planRemoval(of: Self.sentry)
        try #require(try await waitUntil { brew.fake.calls.contains { $0.hasPrefix("uses") } })
        #expect(module.isPreparingRemoval)
        module.stop()
        await module.waitUntilIdle()

        #expect(module.sourceRemoval == nil)
        #expect(!module.isPreparingRemoval)
        withExtendedLifetime(brew) {}
    }

    @Test func noPlanWhileACommandRuns() async throws {
        let brew = try SourcesBrew()
        let module = await loaded(brew.fake)
        try brew.holdInstall()
        module.install(wget)
        try #require(try await waitUntil { module.isBusy })

        module.planRemoval(of: Self.sentry)
        try brew.releaseInstall()
        await module.waitUntilIdle()

        #expect(module.sourceRemoval == nil)
        withExtendedLifetime(brew) {}
    }

    @Test func oneQuestionAtATime() async throws {
        let brew = try InstalledBrew()
        let module = await loaded(brew.fake)
        let uses = { brew.fake.calls.count { $0.hasPrefix("uses") } }

        try brew.write("hold.uses")
        module.prepareUninstall(["formula:getsentry/tools/sentry-cli"])
        module.planRemoval(of: Self.sentry)
        try brew.remove("hold.uses")
        await module.waitUntilIdle()
        #expect(module.uninstallPlan != nil)
        #expect(module.sourceRemoval == nil)
        module.cancelUninstall()

        try brew.write("hold.uses")
        module.planRemoval(of: Self.sentry)
        try #require(try await waitUntil { uses() == 2 })
        module.prepareUninstall(["formula:getsentry/tools/sentry-cli"])
        try brew.remove("hold.uses")
        await module.waitUntilIdle()
        #expect(module.sourceRemoval != nil)
        #expect(module.uninstallPlan == nil)
        withExtendedLifetime(brew) {}
    }
}

/// A fake brew with getsentry/tools/sentry-cli installed, which has a service, and
/// getsentry/tools/sentry-wizard, which brew refuses to load. Its files change its answers.
private final class InstalledBrew {
    let fake: FakeBrew
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "nifto-removal-\(UUID().uuidString)")

    init(service: String = "[]") throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fake = try FakeBrew(
            #"""
            d='\#(folder.path)'
            if [ "$1 $3 $4" = "info --formula getsentry/tools/sentry-wizard" ]; then
              tap=getsentry/tools
              echo "Error: Refusing to load formula $tap/sentry-wizard from untrusted tap $tap." >&2
              exit 1
            fi
            case "$1" in
            --version) echo 'Homebrew 7.0.21' ;;
            info) echo '{"formulae": [{"name": "sentry-cli", "full_name": "getsentry/tools/sentry-cli", "desc": "",
              "homepage": null, "versions": {"stable": "1"}, "outdated": false, "pinned": false,
              "installed": [{"version": "1", "installed_on_request": true}]}], "casks": []}' ;;
            outdated) echo '{"formulae": [], "casks": []}' ;;
            list) if [ "$2" = --formula ] && [ -e "$d/hides" ]; then
              printf 'getsentry/tools/sentry-cli\ngetsentry/tools/sentry-wizard\n'; fi ;;
            uses) while [ -e "$d/hold.uses" ]; do sleep 0.05; done ;;
            services) case "$2" in
              info) cat "$d/service" ;;
              stop) if [ -e "$d/stopped" ]; then cp "$d/stopped" "$d/service"; fi ;;
              esac ;;
            uninstall) while [ -e "$d/hold.uninstall" ]; do sleep 0.05; done
              if [ -e "$d/uninstall.fails" ]; then echo 'Error: no' >&2; exit 1; fi ;;
            tap-info) echo '[{"name": "getsentry/tools", "official": false, "trusted": false}]' ;;
            trust) echo '{"taps": [], "formulae": [], "casks": [], "commands": []}' ;;
            config) echo 'HOMEBREW_VERSION: 7.0.21' ;;
            esac
            """#)
        try write("service", service)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func write(_ file: String, _ text: String = "") throws {
        try text.write(to: folder.appending(path: file), atomically: true, encoding: .utf8)
    }

    func remove(_ file: String) throws { try FileManager.default.removeItem(at: folder.appending(path: file)) }
}
