// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Clean Up and the services of the unused dependencies, on the fake brew of the
/// services tests: colima stands for an unused dependency with a service.
@MainActor
@Suite("Clean up and services", .serialized, .timeLimit(.minutes(1)))
struct HomebrewCleanupServicesTests {
    private func loaded(_ fake: HomebrewServicesTests.ServiceBrew) async -> HomebrewModule {
        let module = makeModule(fake.brew)
        module.reload()
        await module.waitUntilIdle()
        return module
    }

    /// The analysis lists colima as an unused dependency; `brew uninstall` succeeds. `cleanup`:
    /// shell code run by `brew cleanup` itself, not by its dry runs (to make it fail).
    private static func unusedColima(cleanup: String = "") -> String {
        """
        cleanup) [ "$2" = --dry-run ] || { :; \(cleanup) } ;;
        autoremove) printf '==> Would autoremove 1 unneeded formula:\\ncolima\\n' ;;
        uninstall) ;;
        """
    }

    private func analysed(_ fake: HomebrewServicesTests.ServiceBrew) async throws -> HomebrewModule {
        let module = await loaded(fake)
        module.previewCleanup()
        await module.waitUntilIdle()
        try #require(module.autoremovePreview == ["colima"])
        return module
    }

    /// The confirmation shows the services as they are now: the analysis reads them, even
    /// before any reload did.
    @Test func theAnalysisReadsTheServices() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.running, extra: Self.unusedColima())
        let module = makeModule(fake.brew)

        module.previewCleanup()
        await module.waitUntilIdle()

        #expect(fake.brew.calls.contains("services info --all --json"))
        #expect(module.cleanupChoice(pruneAll: false)?.servicesToStop.map(\.name) == ["colima"])
    }

    /// Old versions and cache first, then the service of the unused
    /// dependency is stopped, then the dependency goes, by name.
    @Test func cleanupStopsTheServiceOfAnUnusedDependencyBeforeUninstallingIt() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.registered,
            services: #"stop) echo '\#(HomebrewServicesTests.stopped)' > "$STATE" ;;"#,
            extra: Self.unusedColima())
        let module = try await analysed(fake)

        module.cleanup(pruneAllCache: false)
        await module.waitUntilIdle()

        let calls = fake.brew.calls
        let cleanup = try #require(calls.firstIndex(of: "cleanup"))
        let stop = try #require(calls.firstIndex(of: "services stop --max-wait=30 colima"))
        let uninstall = try #require(calls.firstIndex(of: "uninstall --formula colima"))
        #expect(cleanup < stop)
        #expect(stop < uninstall)
        #expect(!calls.contains("autoremove"))
        #expect(module.session.errorMessage == nil)
    }

    /// A cleanup that fails touches no service and uninstalls nothing.
    @Test func aFailedCleanupTouchesNoService() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.registered,
            extra: Self.unusedColima(cleanup: "echo 'Error: boom' >&2; exit 1;"))
        let module = try await analysed(fake)

        module.cleanup(pruneAllCache: false)
        await module.waitUntilIdle()

        #expect(fake.brew.calls.contains("cleanup"))
        #expect(!fake.brew.calls.contains { $0.hasPrefix("services stop") })
        #expect(!fake.brew.calls.contains { $0.hasPrefix("uninstall") })
    }

    /// The stop printed "Unable to stop" and the service is still loaded: the dependency stays.
    @Test func aServiceThatStaysLoadedKeepsItsUnusedDependency() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.registered,
            services: "stop) echo 'Warning: Unable to stop `colima`' >&2 ;;",
            extra: Self.unusedColima())
        let module = try await analysed(fake)

        module.cleanup(pruneAllCache: false)
        await module.waitUntilIdle()

        #expect(fake.brew.calls.contains("services stop --max-wait=30 colima"))
        #expect(!fake.brew.calls.contains { $0.hasPrefix("uninstall") })
        #expect(module.session.errorMessage?.contains("Unable to stop") == true)
    }

    /// No service to stop: the dependency goes right after the cleanup.
    @Test func anUnusedDependencyWithoutAServiceGoesWithoutAStop() async throws {
        let fake = try HomebrewServicesTests.ServiceBrew(
            service: HomebrewServicesTests.stopped, extra: Self.unusedColima())
        let module = try await analysed(fake)

        module.cleanup(pruneAllCache: false)
        await module.waitUntilIdle()

        #expect(!fake.brew.calls.contains { $0.hasPrefix("services stop") })
        #expect(fake.brew.calls.contains("uninstall --formula colima"))
    }
}
