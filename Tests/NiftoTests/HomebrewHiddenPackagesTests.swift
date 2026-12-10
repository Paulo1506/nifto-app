// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Installed packages brew leaves out of `brew info --installed`, found through `brew list`.
@MainActor
@Suite("Homebrew hidden packages", .serialized, .timeLimit(.minutes(1)))
struct HomebrewHiddenPackagesTests {

    private let store: TemporaryDefaults

    init() throws {
        store = try TemporaryDefaults()
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    /// brew leaves sentry-cli out of `brew info --installed` without a word (its new name is in
    /// an untrusted tap); `brew list` still has it. jq is listed too, but brew can describe it.
    @Test func reloadFindsPackagesBrewHides() async throws {
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript(
                #"list) if [ "$2" = --formula ]; then printf 'wget\ngetsentry/tools/sentry-cli\njq\n'; fi ;;"#,
                before: #"""
                    if [ "$1 $3 $4" = "info --formula getsentry/tools/sentry-cli" ]; then
                      echo 'Error: Refusing to load formula getsentry/tools/sentry from untrusted tap.' >&2
                      exit 1
                    fi
                    if [ "$1 $3 $4" = "info --formula jq" ]; then echo '{"formulae": [], "casks": []}'; exit 0; fi
                    """#))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(
            module.hidden == [
                BrewHiddenPackage(
                    ref: BrewPackageRef(name: "getsentry/tools/sentry-cli", kind: .formula),
                    reason: "Refusing to load formula getsentry/tools/sentry from untrusted tap.")
            ])
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// A reload cancelled while it checks hidden packages leaves the note as it was, instead
    /// of blanking it until the next reload.
    @Test func aCancelledReloadKeepsTheNote() async throws {
        let gate = FileManager.default.temporaryDirectory.appending(path: "nifto-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: gate) }
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript(
                #"list) if [ "$2" = --formula ]; then printf 'wget\nsentry-cli\n'; fi ;;"#,
                before: """
                    if [ "$1 $3 $4" = "info --formula sentry-cli" ]; then
                      while [ -f '\(gate.path)' ]; do sleep 0.05; done
                      echo 'Error: Refusing to load formula sentry.' >&2; exit 1
                    fi
                    """))
        let module = makeModule(brew)
        module.reload()
        await module.waitUntilIdle()
        #expect(module.hidden.map(\.ref.name) == ["sentry-cli"])

        // The second reload waits in its check for sentry-cli; turning the module off cancels it.
        try Data().write(to: gate)
        module.reload()
        let waiting = try await waitUntil { brew.calls.count { $0.hasSuffix("--formula sentry-cli") } == 2 }
        try #require(waiting)
        module.stop()
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()

        #expect(module.hidden.map(\.ref.name) == ["sentry-cli"])
        withExtendedLifetime(brew) {}
    }

    /// The list is still shown when the check for hidden packages fails.
    @Test func aFailedHiddenCheckKeepsTheList() async throws {
        let brew = try FakeBrew(HomebrewModuleTests.brewScript("list) echo 'Error: boom' >&2; exit 1 ;;"))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.hidden.isEmpty)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }
}
