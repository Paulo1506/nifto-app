// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Homebrew's analytics setting, shown in Settings › Homebrew.
@MainActor
@Suite("Homebrew analytics", .serialized, .timeLimit(.minutes(1)))
struct HomebrewAnalyticsTests {

    /// How the fake brew answers `analytics on|off`.
    enum Write {
        /// Records the choice, like brew.
        case records
        /// Exits with 0 and records nothing, like brew without its git config.
        case ignores
        /// Exits with 1, like brew when `git config` cannot write.
        case fails
    }

    private let store: TemporaryDefaults
    /// Holds the state the fake brew reports, as brew keeps it in its own settings.
    private let state: URL

    init() throws {
        store = try TemporaryDefaults()
        state = FileManager.default.temporaryDirectory.appending(path: "analytics-\(UUID().uuidString)")
    }

    /// A brew whose analytics start `enabled`. `keptOff`: `HOMEBREW_NO_ANALYTICS` is set, so
    /// brew reports them off whatever it records.
    private func fakeBrew(enabled: Bool, keptOff: Bool = false, write: Write = .records) throws -> FakeBrew {
        try (enabled ? "enabled" : "disabled").write(to: state, atomically: true, encoding: .utf8)
        let shown = keptOff ? "echo disabled" : "cat '\(state.path)'"
        let change =
            switch write {
            case .records: #"on) echo enabled > '\#(state.path)' ;; off) echo disabled > '\#(state.path)' ;;"#
            case .ignores: "on|off) exit 0 ;;"
            case .fails: "on|off) echo 'Error: could not lock config file' >&2; exit 1 ;;"
            }
        return try FakeBrew(
            HomebrewModuleTests.brewScript(
                #"""
                analytics)
                  case "$2" in
                  \#(change)
                  *) echo "InfluxDB analytics are $(\#(shown))."; echo 'Google Analytics were destroyed.' ;;
                  esac ;;
                config) echo 'HOMEBREW_VERSION: 7.0.20'\#(keptOff ? "; echo 'HOMEBREW_NO_ANALYTICS: set'" : "") ;;
                """#))
    }

    private func makeModule(_ brew: FakeBrew) -> HomebrewModule {
        HomebrewModule(client: BrewClient(executable: brew.url), defaults: store.defaults)
    }

    private func loadedModule(_ brew: FakeBrew) async -> HomebrewModule {
        let module = makeModule(brew)
        module.loadAnalytics()
        await module.waitUntilIdle()
        return module
    }

    @Test func readsTheSettingWhenAsked() async throws {
        let brew = try fakeBrew(enabled: true)
        let module = makeModule(brew)
        #expect(module.analytics == .notLoaded)
        #expect(!module.canChangeAnalytics)

        module.loadAnalytics()
        await module.waitUntilIdle()

        #expect(module.analytics == .loaded(.on))
        #expect(module.canChangeAnalytics)
        try? FileManager.default.removeItem(at: state)
        withExtendedLifetime(brew) {}
    }

    @Test func turningAnalyticsOffRunsBrewThenReadsItBack() async throws {
        let brew = try fakeBrew(enabled: true)
        let module = await loadedModule(brew)

        module.setAnalytics(false)
        // Shown at once, before brew answers.
        #expect(module.analytics == .loaded(.off))
        await module.waitUntilIdle()

        #expect(brew.calls.contains("analytics off"))
        #expect(module.analytics == .loaded(.off))
        #expect(!module.analyticsChangeFailed)
        try? FileManager.default.removeItem(at: state)
        withExtendedLifetime(brew) {}
    }

    /// An exit code 0 proves nothing (brew skips the write without its git config): the state
    /// shown is the one read back, and Settings says the change did not happen.
    @Test(arguments: [Write.ignores, .fails])
    func aChangeBrewDidNotMakeIsUndoneAndSaid(write: Write) async throws {
        let brew = try fakeBrew(enabled: true, write: write)
        let module = await loadedModule(brew)

        module.setAnalytics(false)
        await module.waitUntilIdle()

        #expect(module.analytics == .loaded(.on))
        #expect(module.analyticsChangeFailed)
        #expect((module.session.errorMessage != nil) == (write == .fails))
        try? FileManager.default.removeItem(at: state)
        withExtendedLifetime(brew) {}
    }

    /// The variable wins over `brew analytics on`: the switch stays off and nothing runs.
    @Test func aVariableThatKeepsAnalyticsOffIsNotFought() async throws {
        let brew = try fakeBrew(enabled: false, keptOff: true)
        let module = await loadedModule(brew)
        #expect(module.analytics == .loaded(.keptOffByVariable))
        #expect(!module.canChangeAnalytics)

        module.setAnalytics(true)
        await module.waitUntilIdle()

        #expect(!brew.calls.contains("analytics on"))
        #expect(module.analytics == .loaded(.keptOffByVariable))
        try? FileManager.default.removeItem(at: state)
        withExtendedLifetime(brew) {}
    }

    /// An answer Nifto cannot read leaves the switch unavailable, with no error banner: the
    /// rest of the module works.
    @Test func anUnreadableAnswerIsSaidQuietly() async throws {
        let brew = try FakeBrew(
            HomebrewModuleTests.brewScript("analytics) echo 'Analytics: maybe' ;;\nconfig) echo ok ;;"))
        let module = await loadedModule(brew)

        #expect(module.analytics == .unreadable)
        #expect(!module.canChangeAnalytics)
        #expect(module.session.errorMessage == nil)
        withExtendedLifetime(brew) {}
    }
}
