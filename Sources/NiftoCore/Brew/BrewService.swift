// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Loaded in launchd now, and registered to start with the session: brew keeps the two apart.
///
/// What is said of brew here was read in Homebrew 7.0.21.
public struct BrewService: Sendable, Hashable {
    public enum Status: Sendable, Hashable {
        case running(pid: Int)
        case stopped
        case error(exitCode: Int)
        case scheduled
        case unknown
        case administrator
    }

    public enum Schedule: Sendable, Hashable {
        case interval(seconds: Int)
        case cron(String)
    }

    public let name: String
    public let status: Status
    public let isLoaded: Bool
    public let isRegistered: Bool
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

    public var isLeftBehindByUninstall: Bool { isLoaded || isRunning || isRegistered }

    /// An unknown state is stopped too: brew stops a loaded service whatever its status.
    public var canBeStoppedByNifto: Bool { status != .administrator }

    public var shownLogPath: String? {
        if case .error = status { return errorLogPath ?? logPath }
        return logPath ?? errorLogPath
    }
}

public enum BrewServiceCommand: Sendable, Hashable {
    case start
    case run
    case stop
    case stopKeepingRegistration
    case restart

    /// `--max-wait`: `stop` waits up to 60 s by default, too long for the commands that come after it.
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

public enum BrewServiceControl: Sendable {
    case start
    case stop
    case restart
    case startWithSession(Bool)

    public func commands(for service: BrewService) -> [BrewServiceCommand] {
        guard Self.controls(service) else { return [] }
        let loaded = service.isLoaded || service.isRunning
        switch self {
        case .start:
            if service.isRunning { return [] }
            // Not `start` nor `run`: launchd refuses a job already loaded ("Bootstrap failed: 5", tried).
            if loaded { return [.restart] }
            return service.isRegistered ? [.start] : [.run]
        case .stop:
            // Not `kill`, which does nothing on a `keep_alive` service, nor plain `stop`, which also unregisters.
            return loaded ? [.stopKeepingRegistration] : []
        case .restart:
            return service.isRunning ? [.restart] : []
        case .startWithSession(true):
            if service.isRegistered { return [] }
            // brew has no command that registers without starting.
            return loaded ? [.stop, .start] : [.start]
        case .startWithSession(false):
            if !service.isRegistered { return [] }
            return service.isRunning ? [.stop, .run] : [.stop]
        }
    }

    public func applies(to service: BrewService) -> Bool { !commands(for: service).isEmpty }

    public static func controls(_ service: BrewService) -> Bool {
        switch service.status {
        case .administrator, .unknown: false
        case .running, .stopped, .error, .scheduled: true
        }
    }

    public func writes(for services: [BrewService]) throws -> [BrewWrite] {
        var groups: [(commands: [BrewServiceCommand], names: [String])] = []
        for service in services {
            let commands = commands(for: service)
            guard !commands.isEmpty else { continue }
            // `restart` takes one service each: when one is loaded but not registered, brew runs them all with `run`,
            // which unregisters the others (`services/subcommand/restart.rb`, Homebrew 7.0.21).
            if !commands.contains(.restart), let index = groups.firstIndex(where: { $0.commands == commands }) {
                groups[index].names.append(service.name)
            } else {
                groups.append((commands, [service.name]))
            }
        }
        return try groups.flatMap { group in try group.commands.map { try BrewWrite.service($0, group.names) } }
    }

    /// brew's exit code proves nothing: some refusals exit 0 ("already started", "Unable to stop").
    public func isDone(by service: BrewService) -> Bool {
        let loaded = service.isLoaded || service.isRunning
        switch self {
        case .start, .restart: return loaded
        case .stop: return !loaded
        case .startWithSession(let registered): return service.isRegistered == registered
        }
    }
}
