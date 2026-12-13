// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("BrewService")
struct BrewServiceTests {

    // MARK: Decoding

    /// The first entry is `brew services info --all --json` on Homebrew 7.0.21 (2026-12-13), with
    /// the home folder replaced; the others change the fields each status needs
    /// (`services/formula_wrapper.rb`, `to_hash`).
    private static let json = """
        [
          {"name": "colima", "service_name": "sh.brew.colima", "running": false, "loaded": false,
           "schedulable": false, "pid": null, "exit_code": null, "user": null, "status": "none",
           "file": "/opt/homebrew/opt/colima/sh.brew.colima.plist", "registered": false, "loaded_file": null,
           "command": "/opt/homebrew/opt/colima/bin/colima start -f", "working_dir": "/Users/someone",
           "root_dir": null, "log_path": "/opt/homebrew/var/log/colima.log",
           "error_log_path": "/opt/homebrew/var/log/colima.log", "interval": null, "cron": null},
          {"name": "postgresql@17", "running": true, "loaded": true, "pid": 812, "exit_code": 0,
           "user": "someone", "status": "started", "registered": true,
           "log_path": "/opt/homebrew/var/log/postgresql@17.log", "error_log_path": null},
          {"name": "docker", "running": false, "loaded": true, "pid": null, "exit_code": 78,
           "user": "someone", "status": "error", "registered": false,
           "log_path": "/opt/homebrew/var/log/docker.log", "error_log_path": "/opt/homebrew/var/log/docker.err"},
          {"name": "backup", "running": false, "loaded": true, "exit_code": 0, "status": "scheduled",
           "registered": true, "interval": 3600},
          {"name": "nightly", "running": false, "loaded": true, "exit_code": 0, "status": "scheduled",
           "registered": true, "cron": "0 3 * * *"},
          {"name": "dnsmasq", "running": false, "loaded": false, "user": "root", "status": "none",
           "registered": false},
          {"name": "odd", "status": "other"},
          {"name": "stopped", "running": false, "loaded": true, "exit_code": 0, "status": "stopped",
           "registered": true}
        ]
        """

    private func decoded() throws -> [String: BrewService] {
        let services = try BrewParser.services(from: Data(Self.json.utf8))
        return Dictionary(uniqueKeysWithValues: services.map { ($0.name, $0) })
    }

    @Test func readsEachStatus() throws {
        let services = try decoded()
        #expect(services["colima"]?.status == .stopped)
        #expect(services["postgresql@17"]?.status == .running(pid: 812))
        #expect(services["docker"]?.status == .error(exitCode: 78))
        #expect(services["backup"]?.status == .scheduled)
        #expect(services["odd"]?.status == .unknown)
        #expect(services["stopped"]?.status == .stopped)
    }

    /// brew reads a root service's state in the user's launchd domains only: its status means
    /// nothing here, whatever it says.
    @Test func aServiceStartedAsRootIsTheAdministrators() throws {
        #expect(try decoded()["dnsmasq"]?.status == .administrator)
    }

    @Test func readsLoadedAndRegisteredApart() throws {
        let services = try decoded()
        let colima = try #require(services["colima"])
        #expect(!colima.isLoaded && !colima.isRegistered)
        let docker = try #require(services["docker"])
        #expect(docker.isLoaded && !docker.isRegistered)
        // Fields missing for a service whose formula gives no command: not loaded, not registered.
        let odd = try #require(services["odd"])
        #expect(!odd.isLoaded && !odd.isRegistered && odd.logPath == nil)
    }

    @Test func readsTheScheduleAndTheLogs() throws {
        let services = try decoded()
        #expect(services["backup"]?.schedule == .interval(seconds: 3600))
        #expect(services["nightly"]?.schedule == .cron("0 3 * * *"))
        #expect(services["colima"]?.schedule == nil)
        // A service in error opens its error log; the others their output.
        #expect(services["docker"]?.shownLogPath == "/opt/homebrew/var/log/docker.err")
        #expect(services["postgresql@17"]?.shownLogPath == "/opt/homebrew/var/log/postgresql@17.log")
    }

    @Test func anUnexpectedAnswerIsAnError() {
        #expect(throws: BrewParser.ParseError.self) { try BrewParser.services(from: Data("Error: …".utf8)) }
        #expect(throws: BrewParser.ParseError.self) { try BrewParser.services(from: Data(#"[{"name": "x"}]"#.utf8)) }
    }

    // MARK: Commands

    private static func service(
        _ status: BrewService.Status, loaded: Bool, registered: Bool, name: String = "colima"
    ) -> BrewService {
        BrewService(name: name, status: status, isLoaded: loaded, isRegistered: registered)
    }

    /// One cell of the table: a control, a service's state, and the commands expected.
    struct Cell: Sendable, CustomTestStringConvertible {
        let control: BrewServiceControl
        let service: BrewService
        let expected: [BrewServiceCommand]

        init(_ control: BrewServiceControl, _ service: BrewService, _ expected: [BrewServiceCommand]) {
            self.control = control
            self.service = service
            self.expected = expected
        }

        var testDescription: String { "\(control) on \(service.status), loaded \(service.isLoaded)" }
    }

    /// The table of the lot sheet (§7), one cell per case: break one, its case fails.
    @Test(
        arguments: [
            // Start: `restart` on a loaded service (launchd refuses a second bootstrap), else start or run.
            Cell(BrewServiceControl.start, service(.running(pid: 1), loaded: true, registered: true), []),
            Cell(.start, service(.stopped, loaded: true, registered: true), [.restart]),
            Cell(.start, service(.error(exitCode: 78), loaded: true, registered: false), [.restart]),
            Cell(.start, service(.scheduled, loaded: true, registered: true), [.restart]),
            Cell(.start, service(.stopped, loaded: false, registered: true), [.start]),
            Cell(.start, service(.stopped, loaded: false, registered: false), [.run]),
            // Stop keeps the registration, and works on a loaded service without a process.
            Cell(.stop, service(.running(pid: 1), loaded: true, registered: true), [.stopKeepingRegistration]),
            Cell(.stop, service(.error(exitCode: 1), loaded: true, registered: true), [.stopKeepingRegistration]),
            Cell(.stop, service(.stopped, loaded: false, registered: true), []),
            Cell(.restart, service(.running(pid: 1), loaded: true, registered: false), [.restart]),
            Cell(.restart, service(.stopped, loaded: true, registered: true), []),
            // Checking registers, which starts; on a loaded one, a stop first.
            Cell(.startWithSession(true), service(.running(pid: 1), loaded: true, registered: false), [.stop, .start]),
            Cell(.startWithSession(true), service(.scheduled, loaded: true, registered: false), [.stop, .start]),
            Cell(.startWithSession(true), service(.stopped, loaded: false, registered: false), [.start]),
            Cell(.startWithSession(true), service(.stopped, loaded: false, registered: true), []),
            // Unchecking unregisters; a running one is run again, unregistered.
            Cell(.startWithSession(false), service(.running(pid: 1), loaded: true, registered: true), [.stop, .run]),
            Cell(.startWithSession(false), service(.scheduled, loaded: true, registered: true), [.stop]),
            Cell(.startWithSession(false), service(.stopped, loaded: false, registered: true), [.stop]),
            Cell(.startWithSession(false), service(.stopped, loaded: false, registered: false), []),
            // Nothing Nifto can do without sudo, or without a known state.
            Cell(.stop, service(.administrator, loaded: true, registered: true), []),
            Cell(.start, service(.unknown, loaded: false, registered: false), []),
        ])
    func eachControlRunsTheCommandsItsStateNeeds(_ cell: Cell) {
        #expect(cell.control.commands(for: cell.service) == cell.expected)
        #expect(cell.control.applies(to: cell.service) == !cell.expected.isEmpty)
    }

    @Test func servicesThatNeedTheSameCommandsShareThem() throws {
        let writes = try BrewServiceControl.start.writes(for: [
            Self.service(.stopped, loaded: false, registered: false, name: "a"),
            Self.service(.running(pid: 1), loaded: true, registered: true, name: "skipped"),
            Self.service(.error(exitCode: 1), loaded: true, registered: true, name: "b"),
            Self.service(.stopped, loaded: false, registered: false, name: "c"),
            Self.service(.error(exitCode: 1), loaded: true, registered: false, name: "d"),
        ])
        // `restart` names one service each: brew would `run` every target, unregistering b.
        #expect(
            writes.map(\.commandLine) == [
                "brew services run a c", "brew services restart b", "brew services restart d",
            ])
        #expect(writes.map(\.changes) == [.services, .services, .services])
        let checked = try BrewServiceControl.startWithSession(true).writes(for: [
            Self.service(.running(pid: 1), loaded: true, registered: false)
        ])
        #expect(
            checked.map(\.commandLine) == ["brew services stop --max-wait=30 colima", "brew services start colima"])
        #expect(checked.first?.action == .service(.stop, ["colima"]))
    }

    /// What is read back after the commands: brew exits 0 on "already started" and on
    /// "Unable to stop".
    @Test func tellsWhetherTheServiceIsAsAsked() {
        let running = Self.service(.running(pid: 1), loaded: true, registered: false)
        let stopped = Self.service(.stopped, loaded: false, registered: true)
        #expect(BrewServiceControl.start.isDone(by: running))
        #expect(!BrewServiceControl.start.isDone(by: stopped))
        #expect(BrewServiceControl.stop.isDone(by: stopped))
        #expect(!BrewServiceControl.stop.isDone(by: running))
        #expect(BrewServiceControl.startWithSession(true).isDone(by: stopped))
        #expect(!BrewServiceControl.startWithSession(true).isDone(by: running))
    }

    @Test func refusesInvalidNames() {
        #expect(throws: BrewError.self) { try BrewWrite.service(.start, []) }
        #expect(throws: BrewError.self) { try BrewWrite.service(.stop, ["--all"]) }
    }
}
