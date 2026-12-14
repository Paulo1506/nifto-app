// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The background service of an installed formula, as `brew services info --all --json` gives it.
///
/// Two axes brew keeps apart: whether the service is **loaded** in launchd now (running or
/// not), and whether it is **registered**, its file in `~/Library/LaunchAgents`, so it starts
/// with the session. Which command does what depends on both (`BrewServiceControl`).
public struct BrewService: Sendable, Hashable {
    /// What the service is doing, from brew's `status` (`services/formula_wrapper.rb`, `to_hash`).
    public enum Status: Sendable, Hashable {
        /// `started`: it has a process.
        case running(pid: Int)
        /// `none` (not loaded) or `stopped` (loaded, last exit 0).
        case stopped
        /// `error`: loaded, no process, last exit not 0.
        case error(exitCode: Int)
        /// `scheduled`: loaded, run at an interval or a time (`interval`, `cron`).
        case scheduled
        /// `unknown` or `other`: brew could not tell.
        case unknown
        /// Started with `sudo brew services`: brew reads only the user's launchd domains without
        /// sudo (`services/system.rb`), so its run state is not known here.
        case administrator
    }

    /// When a scheduled service runs: every so many seconds, or a cron line.
    public enum Schedule: Sendable, Hashable {
        case interval(seconds: Int)
        case cron(String)
    }

    /// The formula's name (`colima`), without its tap.
    public let name: String
    public let status: Status
    /// Loaded in launchd: a process, or a job launchd keeps (stopped, in error, scheduled).
    public let isLoaded: Bool
    /// Its file is in `~/Library/LaunchAgents`: it starts with the session.
    public let isRegistered: Bool
    /// Where the service writes its output, if the formula says.
    public let logPath: String?
    public let errorLogPath: String?
    public let schedule: Schedule?

    public var id: String { name }

    public var isRunning: Bool {
        if case .running = status { true } else { false }
    }

    public init(
        name: String, status: Status, isLoaded: Bool, isRegistered: Bool, logPath: String? = nil,
        errorLogPath: String? = nil, schedule: Schedule? = nil
    ) {
        self.name = name
        self.status = status
        self.isLoaded = isLoaded
        self.isRegistered = isRegistered
        self.logPath = logPath
        self.errorLogPath = errorLogPath
        self.schedule = schedule
    }

    /// brew uninstalls a formula without touching its service (no service call in
    /// `uninstall.rb` nor `keg.rb`): one loaded or registered stays behind, running or starting
    /// with the session, out of sight (`brew services list` reads installed formulae only).
    public var isLeftBehindByUninstall: Bool { isLoaded || isRunning || isRegistered }

    /// Whether Nifto can stop it before its formula goes. Unlike the service controls
    /// (`BrewServiceControl.controls`), an unknown state is stopped too: brew stops a loaded
    /// service whatever its status (`Cli.stop` reads `loaded?`, not the status). Not one an
    /// administrator started: brew asks for sudo.
    public var canBeStoppedByNifto: Bool { status != .administrator }

    /// The log to open: the error log for a service in error, else its output.
    public var shownLogPath: String? {
        if case .error = status { return errorLogPath ?? logPath }
        return logPath ?? errorLogPath
    }
}

/// A `brew services` subcommand on one or several services.
public enum BrewServiceCommand: Sendable, Hashable {
    /// Runs it now and registers it (`start`).
    case start
    /// Runs it now, not registered (`run`).
    case run
    /// Stops it and unregisters it (`stop`).
    case stop
    /// Stops it, still registered (`stop --keep`).
    case stopKeepingRegistration
    /// Stops it if loaded, then starts it again, registered or not as before (`restart.rb`).
    case restart

    /// `stop` waits up to 60 s by default for a service to stop (`stop.rb`, `--max-wait`): the
    /// write slot stays held meanwhile, so Nifto waits less. `restart` takes no such option and
    /// waits as long as it takes (`Cli.stop` is called with `max_wait: 0`, "wait indefinitely";
    /// `restart.rb`, `cli.rb`): Stop on the Homebrew line still interrupts it.
    var arguments: [String] {
        switch self {
        case .start: ["services", "start"]
        case .run: ["services", "run"]
        case .stop: ["services", "stop", "--max-wait=30"]
        case .stopKeepingRegistration: ["services", "stop", "--keep", "--max-wait=30"]
        case .restart: ["services", "restart"]
        }
    }
}

/// What the user asks of a service, and the brew commands that do it. brew mixes the two axes
/// (`stop` also unregisters, `start` also registers), so each control is keyed on whether the
/// service is loaded and registered, not only on whether it runs.
public enum BrewServiceControl: Sendable {
    case start
    case stop
    case restart
    /// The "start with the session" checkbox, checked or not.
    case startWithSession(Bool)

    /// The commands, in order. Empty: the control does not apply to this service.
    ///
    /// - Start on a loaded service without a process is `restart`: `start` and `run` would
    ///   bootstrap it again without a bootout (`cli.rb`), and launchd refuses a job already
    ///   loaded ("Bootstrap failed: 5", tried on a throwaway agent).
    /// - Stop is `stop --keep`: `kill` does nothing on a `keep_alive` service (`cli.rb`, "can't
    ///   be killed"), and the registration is the checkbox's business.
    /// - brew has no command that registers without starting: checking the box starts the
    ///   service, and changing it on a running one stops it for a moment.
    public func commands(for service: BrewService) -> [BrewServiceCommand] {
        guard Self.controls(service) else { return [] }
        let loaded = service.isLoaded || service.isRunning
        switch self {
        case .start:
            if service.isRunning { return [] }
            if loaded { return [.restart] }
            return service.isRegistered ? [.start] : [.run]
        case .stop:
            return loaded ? [.stopKeepingRegistration] : []
        case .restart:
            return service.isRunning ? [.restart] : []
        case .startWithSession(true):
            if service.isRegistered { return [] }
            return loaded ? [.stop, .start] : [.start]
        case .startWithSession(false):
            if !service.isRegistered { return [] }
            return service.isRunning ? [.stop, .run] : [.stop]
        }
    }

    public func applies(to service: BrewService) -> Bool { !commands(for: service).isEmpty }

    /// Whether Nifto controls this service at all: not one an administrator started (brew
    /// refuses without sudo), nor one whose state brew did not say.
    public static func controls(_ service: BrewService) -> Bool {
        switch service.status {
        case .administrator, .unknown: false
        case .running, .stopped, .error, .scheduled: true
        }
    }

    /// The brew commands for several services at once: those that need the same commands share
    /// them (`brew services stop a b`), in the order the services come. The services it does not
    /// apply to are left out. `restart` names one service each: when one target is loaded
    /// without its file (started with `run`, `ran` in `restart.rb`), brew runs every target with
    /// `run` (`Cli.run(targets, …) if ran.present?`), which would unregister a registered one
    /// named beside it.
    public func writes(for services: [BrewService]) throws -> [BrewWrite] {
        var groups: [(commands: [BrewServiceCommand], names: [String])] = []
        for service in services {
            let commands = commands(for: service)
            guard !commands.isEmpty else { continue }
            if !commands.contains(.restart), let index = groups.firstIndex(where: { $0.commands == commands }) {
                groups[index].names.append(service.name)
            } else {
                groups.append((commands, [service.name]))
            }
        }
        return try groups.flatMap { group in try group.commands.map { try BrewWrite.service($0, group.names) } }
    }

    /// Whether the service, read again after the commands, is as asked. brew reports some
    /// refusals with a warning and exit 0 ("already started", "Unable to stop"), so its exit
    /// code alone proves nothing.
    public func isDone(by service: BrewService) -> Bool {
        let loaded = service.isLoaded || service.isRunning
        switch self {
        case .start, .restart: return loaded
        case .stop: return !loaded
        case .startWithSession(let registered): return service.isRegistered == registered
        }
    }
}
