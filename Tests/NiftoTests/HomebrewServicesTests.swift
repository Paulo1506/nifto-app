// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Services through the module, on a fake brew whose `brew services info` answers from a file
/// that its other commands rewrite, as launchd's state changes.
@MainActor
@Suite("Homebrew services", .serialized, .timeLimit(.minutes(1)))
struct HomebrewServicesTests {

    /// A fake brew with colima (which has a service) and wget (which has none) installed.
    final class ServiceBrew {
        /// What `brew services info` prints; the other commands may rewrite it.
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("services-\(UUID().uuidString)")
        /// colima's installed version, which an upgrade may change.
        let version = FileManager.default.temporaryDirectory.appendingPathComponent("version-\(UUID().uuidString)")
        let brew: FakeBrew

        /// `services`: shell `case` branches for the `brew services` subcommands, before the
        /// default `info` (one of them may replace it); `$STATE` is the file `info` reads.
        /// `extra`: branches for the other commands.
        init(service: String, services: String = "", extra: String = "") throws {
            try service.write(to: state, atomically: true, encoding: .utf8)
            try "0.10.3".write(to: version, atomically: true, encoding: .utf8)
            let colima =
                #"{"name": "colima", "full_name": "colima", "desc": "Containers", "homepage": null, "#
                + #""versions": {"stable": "0.11"}, "installed": [{"version": "%s", "installed_on_request": true}], "#
                + #""outdated": false, "pinned": false}"#
            brew = try FakeBrew(
                """
                STATE='\(state.path)'
                case "$1" in
                --version) echo 'Homebrew 4.6.0' ;;
                info) printf '{"formulae": [%s, %s], "casks": []}' \
                  "$(printf '\(colima)' "$(cat '\(version.path)')")" '\(BrewScript.formula("wget", installed: true))' ;;
                outdated) echo '{"formulae": [], "casks": []}' ;;
                services)
                  case "$2" in
                  \(services)
                  info) cat "$STATE" ;;
                  esac ;;
                \(extra)
                esac
                """)
        }

        func write(_ service: String) throws {
            try service.write(to: state, atomically: true, encoding: .utf8)
        }

        deinit {
            try? FileManager.default.removeItem(at: state)
            try? FileManager.default.removeItem(at: version)
        }
    }

    /// colima's service as `brew services info --json` gives it.
    static func colima(
        status: String, loaded: Bool, registered: Bool, pid: Int? = nil, exitCode: Int? = nil, user: String? = nil
    ) -> String {
        let pid = pid.map(String.init) ?? "null"
        let exit = exitCode.map(String.init) ?? "null"
        let user = user.map { #""\#($0)""# } ?? "null"
        return #"[{"name": "colima", "status": "\#(status)", "loaded": \#(loaded), "registered": \#(registered), "#
            + #""running": \#(pid != "null"), "pid": \#(pid), "exit_code": \#(exit), "user": \#(user), "#
            + #""log_path": "/opt/homebrew/var/log/colima.log", "error_log_path": null}]"#
    }

    static let stopped = colima(status: "none", loaded: false, registered: false)
    static let running = colima(status: "started", loaded: true, registered: false, pid: 812)
    static let registered = colima(status: "started", loaded: true, registered: true, pid: 812)

    private func loaded(_ fake: ServiceBrew) async -> HomebrewModule {
        let module = makeModule(fake.brew)
        module.reload()
        await module.waitUntilIdle()
        return module
    }

    private func service(_ module: HomebrewModule) throws -> BrewService {
        try #require(module.services.services.first { $0.name == "colima" })
    }

    // MARK: Reading

    @Test func theReloadReadsTheServices() async throws {
        let fake = try ServiceBrew(service: Self.stopped)
        let module = makeModule(fake.brew)
        #expect({ if case .notRead = module.services.content { true } else { false } }())

        module.reload()
        await module.waitUntilIdle()

        #expect(try service(module).status == .stopped)
        #expect(fake.brew.calls.contains("services info --all --json"))
        let colima = try #require(module.installed.first { $0.displayName == "colima" })
        #expect(module.row(id: colima.id)?.service?.name == "colima")
    }

    /// An answer brew cannot give (an older brew, a broken install): the filter says so instead of
    /// "No Services", and the packages still show.
    @Test func anUnreadableAnswerIsNotNoServices() async throws {
        let fake = try ServiceBrew(service: "Error: Unknown command: services")
        let module = makeModule(fake.brew)

        module.reload()
        await module.waitUntilIdle()

        #expect({ if case .unreadable = module.services.content { true } else { false } }())
        #expect(module.installed.count == 2)
    }

    @Test func readingAgainShowsAChangeMadeOutsideNifto() async throws {
        let fake = try ServiceBrew(service: Self.stopped)
        let module = await loaded(fake)
        try fake.write(Self.running)

        module.readServices()
        await module.waitUntilIdle()

        #expect(try service(module).status == .running(pid: 812))
    }

    // MARK: Filter

    /// Only formulae with a service, and the search applies to them too.
    @Test func theServicesFilterKeepsTheFormulaeWithAService() async throws {
        let fake = try ServiceBrew(service: Self.stopped)
        let module = await loaded(fake)

        #expect(module.rows(query: "", filter: .services).map(\.package.displayName) == ["colima"])
        #expect(module.rows(query: "col", filter: .services).map(\.package.displayName) == ["colima"])
        #expect(module.rows(query: "wget", filter: .services).isEmpty)
        #expect(module.rows(query: "", filter: .all).count == 2)
    }

    /// Choosing Services while wget (no service) is selected: the Homebrew line takes the
    /// selection back, as for Updates.
    @Test func aPackageWithoutAServiceLeavesTheSelection() async throws {
        let fake = try ServiceBrew(service: Self.stopped)
        let module = await loaded(fake)
        let shown = module.rows(query: "", filter: .services).map(\.id)

        #expect(HomebrewItem.kept([.package("formula:wget")], shown: shown) == [.overview])
        #expect(HomebrewItem.kept([.package("formula:colima")], shown: shown) == [.package("formula:colima")])
    }

    // MARK: Commands

    @Test func startOnAStoppedServiceRunsItAndReadsItBack() async throws {
        let fake = try ServiceBrew(
            service: Self.stopped, services: #"run) cp "$STATE.running" "$STATE" ;;"#)
        try Self.running.write(toFile: fake.state.path + ".running", atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: fake.state.path + ".running") }
        let module = await loaded(fake)

        module.control(.start, [try service(module)])
        await module.waitUntilIdle()

        let calls = fake.brew.calls
        let run = try #require(calls.firstIndex(of: "services run colima"))
        #expect(calls[(run + 1)...].contains("services info --all --json"))
        #expect(try service(module).status == .running(pid: 812))
        #expect(module.session.errorMessage == nil)
    }

    /// brew prints "already running" and exits 0: the state read back did not change, and the
    /// banner says so with brew's own words (rule 3.11).
    @Test func aCommandBrewIgnoresShowsItsMessage() async throws {
        let fake = try ServiceBrew(
            service: Self.stopped,
            services: "run) echo 'Service `colima` already running, use `brew services restart colima` to restart.' ;;")
        let module = await loaded(fake)

        module.control(.start, [try service(module)])
        await module.waitUntilIdle()

        let message = try #require(module.session.errorMessage)
        #expect(message.hasPrefix("The service of colima did not change."))
        #expect(message.contains("already running"))
    }

    /// Checking the box on a running service: brew cannot register without starting, so it is
    /// stopped, then started (registered).
    @Test func checkingTheBoxOnARunningServiceStopsThenStartsIt() async throws {
        let fake = try ServiceBrew(
            service: Self.running,
            services: #"stop) echo '\#(Self.stopped)' > "$STATE" ;; start) echo '\#(Self.registered)' > "$STATE" ;;"#)
        let module = await loaded(fake)

        module.control(.startWithSession(true), [try service(module)])
        await module.waitUntilIdle()

        let calls = fake.brew.calls.filter { $0.hasPrefix("services s") }
        #expect(calls == ["services stop --max-wait=30 colima", "services start colima"])
        #expect(try service(module).isRegistered)
        #expect(module.session.errorMessage == nil)
    }

    /// Quitting while a service command runs asks first: `stop` may wait up to 30 s. Cut short,
    /// a stop may leave the service running, and a start leave it stopped.
    @Test(arguments: [
        (BrewServiceControl.stop, "services stop --keep --max-wait=30 colima", "may still be running."),
        (BrewServiceControl.start, "services run colima", "may be left stopped."),
    ])
    func quittingDuringAServiceCommandAsksFirst(control: BrewServiceControl, call: String, left: String)
        async throws
    {
        // Stop needs a running service, Start a stopped one.
        let stopping = if case .stop = control { true } else { false }
        let fake = try ServiceBrew(
            service: stopping ? Self.running : Self.stopped, services: "stop|run) sleep 30 ;;")
        let module = await loaded(fake)

        module.control(control, [try service(module)])
        try #require(try await waitUntil { fake.brew.calls.contains(call) })

        let question = try #require(module.quitQuestion)
        #expect(question.title == "Stop the service command?")
        #expect(question.message.hasSuffix("The service of colima " + left))
        module.stop()
        await module.waitUntilIdle()
    }

    // MARK: Uninstall

    /// brew uninstall would leave the service running and registered: it is stopped first.
    @Test func uninstallingStopsTheServiceFirst() async throws {
        let fake = try ServiceBrew(
            service: Self.registered,
            services: #"stop) echo '\#(Self.stopped)' > "$STATE" ;;"#,
            extra: "uses) ;;")
        let module = await loaded(fake)

        module.prepareUninstall(["formula:colima"])
        await module.waitUntilIdle()
        let plan = try #require(module.uninstallPlan)
        #expect(plan.servicesToStop.map(\.package.displayName) == ["colima"])
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        let calls = fake.brew.calls
        let stop = try #require(calls.firstIndex(of: "services stop --max-wait=30 colima"))
        let uninstall = try #require(calls.firstIndex(of: "uninstall --formula colima"))
        #expect(stop < uninstall)
    }

    /// The stop printed "Unable to stop" and exited 0: the service is still loaded, so the
    /// formula is not uninstalled, and the banner gives brew's message.
    @Test func aServiceThatStaysLoadedKeepsItsFormula() async throws {
        let fake = try ServiceBrew(
            service: Self.registered,
            services: "stop) echo 'Warning: Unable to stop `colima` (label: homebrew.mxcl.colima)' >&2 ;;",
            extra: "uses) ;;")
        let module = await loaded(fake)

        module.prepareUninstall(["formula:colima"])
        await module.waitUntilIdle()
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(!fake.brew.calls.contains { $0.hasPrefix("uninstall") })
        #expect(module.session.errorMessage?.contains("Unable to stop") == true)
    }

    /// Only the confirmed packages have their service stopped ("Keep colima" keeps the
    /// needed ones), never one an administrator started: brew asks for sudo.
    @Test func onlyTheConfirmedServicesAreStopped() {
        let needed = Self.formula("colima")
        let safe = Self.formula("redis")
        let root = Self.formula("nginx")
        let service = { (name: String, status: BrewService.Status) in
            BrewService(name: name, status: status, isLoaded: true, isRegistered: true)
        }
        let plan = UninstallPlan(
            items: [
                .init(package: needed, size: nil, service: service("colima", .running(pid: 1))),
                .init(package: safe, size: nil, service: service("redis", .running(pid: 2))),
                .init(package: root, size: nil, service: service("nginx", .administrator)),
            ],
            dependents: [needed.id: [.formula("lima")]])

        #expect(plan.servicesToStop(includingNeeded: true).map(\.name) == ["colima", "redis"])
        #expect(plan.servicesToStop(includingNeeded: false).map(\.name) == ["redis"])
        #expect(plan.administratorServices.map(\.package.displayName) == ["nginx"])
    }

    private static func formula(_ name: String) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: nil, isPinned: false, installedOnRequest: true, homepage: nil)
    }

    /// The stop warned, and the read after it failed: nothing proves the service stopped, so
    /// the formula is not uninstalled.
    @Test func aServiceThatCannotBeReadBackKeepsItsFormula() async throws {
        let fake = try ServiceBrew(
            service: Self.registered,
            services: #"stop) echo 'Warning: Unable to stop `colima`' >&2; echo 'not json' > "$STATE" ;;"#,
            extra: "uses) ;;")
        let module = await loaded(fake)

        module.prepareUninstall(["formula:colima"])
        await module.waitUntilIdle()
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(fake.brew.calls.contains("services stop --max-wait=30 colima"))
        #expect(!fake.brew.calls.contains { $0.hasPrefix("uninstall") })
        #expect(module.session.errorMessage == "Nifto could not read the services from Homebrew.")
    }

    /// brew refuses to stop a service an administrator started (it asks for sudo): Nifto does
    /// not try, and uninstalls the formula, as the confirmation said.
    @Test func anAdministratorServiceIsNotStopped() async throws {
        let fake = try ServiceBrew(
            service: Self.colima(status: "none", loaded: true, registered: true, user: "root"),
            extra: "uses) ;;\nuninstall) ;;")
        let module = await loaded(fake)

        module.prepareUninstall(["formula:colima"])
        await module.waitUntilIdle()
        let plan = try #require(module.uninstallPlan)
        #expect(plan.administratorServices.map(\.package.displayName) == ["colima"])
        module.confirmUninstall(includingNeeded: true)
        await module.waitUntilIdle()

        #expect(!fake.brew.calls.contains { $0.hasPrefix("services stop") })
        #expect(fake.brew.calls.contains("uninstall --formula colima"))
    }

    /// A read started while the command's own read-back runs (the window coming back to the
    /// front) writes last; the command is judged on its own read all the same.
    @Test func aReadStartedMeanwhileDoesNotHideTheResult() async throws {
        let started = FileManager.default.temporaryDirectory.appendingPathComponent("ran-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: started) }
        let fake = try ServiceBrew(
            service: Self.stopped,
            services: #"run) echo '\#(Self.running)' > "$STATE"; touch '\#(started.path)' ;;"#
                + "\ninfo) [ -f '\(started.path)' ] && sleep 1; cat \"$STATE\" ;;")
        let module = await loaded(fake)

        module.control(.start, [try service(module)])
        let info = "services info --all --json"
        try #require(try await waitUntil { fake.brew.calls.filter { $0 == info }.count == 2 })
        module.readServices()
        await module.waitUntilIdle()

        #expect(module.session.errorMessage == nil)
        #expect(try service(module).isRunning)
    }

    // MARK: Upgrade and overview

    /// brew does not restart a service after an upgrade: the details say the old version runs.
    @Test func anUpgradeLeavesThePreviousVersionRunning() async throws {
        let fake = try ServiceBrew(service: Self.running, extra: "upgrade) ;;")
        let module = await loaded(fake)
        try "0.11".write(to: fake.version, atomically: true, encoding: .utf8)

        module.upgrade([BrewPackageRef(name: "colima", kind: .formula)])
        await module.waitUntilIdle()

        let package = try #require(module.installed.first { $0.displayName == "colima" })
        #expect(module.services.runsPreviousVersion(try service(module), installedVersion: package.installedVersion))
        // Restarted: a new process runs the new version.
        try fake.write(Self.colima(status: "started", loaded: true, registered: false, pid: 900))
        module.readServices()
        await module.waitUntilIdle()
        #expect(!module.services.runsPreviousVersion(try service(module), installedVersion: package.installedVersion))
    }

    @Test func theOverviewCountsTheServicesInError() async throws {
        let fake = try ServiceBrew(service: Self.colima(status: "error", loaded: true, registered: false, exitCode: 78))
        let module = await loaded(fake)

        #expect(module.services.inError.map(\.name) == ["colima"])
        #expect(module.servicesInErrorTitle == "1 service in error")
        #expect(module.packageIDs(of: module.services.inError) == ["formula:colima"])
    }
}
