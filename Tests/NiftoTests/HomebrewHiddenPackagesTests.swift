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

    /// brew leaves sentry-cli out of `brew info --installed` without a word (its new name is in
    /// an untrusted tap); `brew list` still has it. jq is listed too, but brew can describe it.
    @Test func reloadFindsPackagesBrewHides() async throws {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                #"list) if [ "$2" = --formula ]; then printf 'wget\ngetsentry/tools/sentry-cli\njq\n'; fi ;;"#,
                before: #"""
                    if [ "$1 $3 $4" = "info --formula getsentry/tools/sentry-cli" ]; then
                      tap=getsentry/tools
                      echo "Error: Refusing to load formula $tap/sentry from untrusted tap $tap." >&2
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
                    reason: "Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.")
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
            BrewScript.wgetOutdated(
                #"list) if [ "$2" = --formula ]; then printf 'wget\nsentry-cli\n'; fi ;;"#,
                before: """
                    if [ "$1 $3 $4" = "info --formula sentry-cli" ]; then
                      while [ -f '\(gate.path)' ]; do sleep 0.05; done
                      echo 'Error: Refusing to load formula sentry.' >&2; exit 1
                    fi
                    """))
        let module = await loadedModule(brew)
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
        let brew = try FakeBrew(BrewScript.wgetOutdated("list) echo 'Error: boom' >&2; exit 1 ;;"))
        let module = makeModule(brew)

        module.reload()
        await module.waitUntilIdle()

        #expect(module.installed.map(\.name) == ["wget"])
        #expect(module.hidden.isEmpty)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }

    /// The orange dot of the Sources line: only when brew's reason names a source to trust.
    @Test func theDotFollowsHiddenPackagesFromSources() async throws {
        let fromSource = try await moduleHiding(
            "Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.")
        #expect(fromSource.hidden.count == 1)
        #expect(fromSource.hasHiddenFromSources)

        let other = try await moduleHiding("Refusing to load formula sentry.")
        #expect(other.hidden.count == 1)
        #expect(!other.hasHiddenFromSources)
    }

    /// A loaded module whose brew refuses the installed sentry-cli for this reason.
    private func moduleHiding(_ reason: String) async throws -> HomebrewModule {
        let brew = try FakeBrew(
            BrewScript.wgetOutdated(
                #"list) if [ "$2" = --formula ]; then printf 'wget\nsentry-cli\n'; fi ;;"#,
                before: """
                    if [ "$1 $3 $4" = "info --formula sentry-cli" ]; then
                      echo 'Error: \(reason)' >&2; exit 1
                    fi
                    """))
        let module = await loadedModule(brew)
        withExtendedLifetime(brew) {}
        return module
    }
}
