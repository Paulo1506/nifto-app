// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("Homebrew settings from brew config", .timeLimit(.minutes(1)))
struct BrewEnvSettingsTests {

    static let config =
        "HOMEBREW_VERSION: 7.0.21\nORIGIN: https://github.com/Homebrew/brew\nHOMEBREW_PREFIX: /opt/homebrew\n"

    private func settings(_ lines: String) -> BrewEnvSettings {
        BrewParser.envSettings(fromConfig: Self.config + lines)
    }

    /// brew's deprecation warning names the variable too; it must not hide the setting, nor count as one.
    /// brew prints it on stderr, which `envSettings()` does not read: this covers the parser alone.
    @Test func readsTrustNotRequired() {
        let warning =
            "Warning: Calling HOMEBREW_NO_REQUIRE_TAP_TRUST is deprecated! "
            + "Use `brew trust` for each non-official tap, formula, cask or command instead.\n"
        let expected = BrewEnvSettings(noRequireTapTrust: true, noAutoUpdate: false, bundleCleanupForced: false)
        #expect(settings(warning + "HOMEBREW_NO_REQUIRE_TAP_TRUST: set\n") == expected)
        #expect(settings(warning) == .none)
    }

    @Test func readsAutoUpdateOff() {
        let expected = BrewEnvSettings(noRequireTapTrust: false, noAutoUpdate: true, bundleCleanupForced: false)
        #expect(settings("HOMEBREW_NO_AUTO_UPDATE: set\n") == expected)
    }

    @Test func readsEitherCleanupName() {
        let expected = BrewEnvSettings(noRequireTapTrust: false, noAutoUpdate: false, bundleCleanupForced: true)
        #expect(settings("HOMEBREW_BUNDLE_FORCE_INSTALL_CLEANUP: set\n") == expected)
        #expect(settings("HOMEBREW_BUNDLE_INSTALL_CLEANUP: set\n") == expected)
    }

    @Test func readsInstallsWithoutTheAPI() {
        let expected = BrewEnvSettings(
            noRequireTapTrust: false, noAutoUpdate: false, bundleCleanupForced: false, noInstallFromAPI: true)
        #expect(settings("HOMEBREW_NO_INSTALL_FROM_API: set\n") == expected)
    }

    @Test func ignoresFalseAndLongerNames() {
        #expect(settings("") == .none)
        #expect(settings("HOMEBREW_NO_AUTO_UPDATE: false\n") == .none)
        #expect(settings("HOMEBREW_NO_AUTO_UPDATE_SECS: 60\n") == .none)
        #expect(settings("\r\nHOMEBREW_NO_AUTO_UPDATE: set\r\n").noAutoUpdate)
    }

    @Test func configRunsWithoutNiftosVariables() {
        let client = BrewClient(executable: URL(filePath: "/opt/homebrew/bin/brew"))
        let environment = client.configEnvironment
        #expect(Set(environment.keys) == ["PATH", "HOME", "NONINTERACTIVE"])
        #expect(environment["PATH"] == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    /// The fake lists every `HOMEBREW_*` variable it receives, as brew does with those the user set.
    @Test func envSettingsIgnoreNiftosOwnVariables() async throws {
        let brew = try FakeBrew(#"env | sed -n 's/^\(HOMEBREW_[A-Z_]*\)=.*/\1: set/p'"#)
        #expect(try await BrewClient(executable: brew.url).envSettings() == .none)
        withExtendedLifetime(brew) {}

        let failing = try FakeBrew("echo 'HOMEBREW_NO_AUTO_UPDATE: set'; echo 'Error: no' >&2; exit 1")
        await #expect(throws: BrewError.self) { try await BrewClient(executable: failing.url).envSettings() }
        withExtendedLifetime(failing) {}
    }

    @Test func envSettingsReadBrewConfig() async throws {
        let brew = try FakeBrew("echo 'HOMEBREW_NO_AUTO_UPDATE: set'")
        #expect(try await BrewClient(executable: brew.url).envSettings().noAutoUpdate)
        #expect(brew.calls == ["config"])
        withExtendedLifetime(brew) {}
    }
}
