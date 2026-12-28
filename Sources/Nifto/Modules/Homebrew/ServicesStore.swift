// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation

@Observable
final class ServicesStore {
    enum Content {
        case notRead
        case read([BrewService])
        case unreadable
    }

    /// A service running when its formula was upgraded: brew does not restart it (no service call in `upgrade.rb`; its
    /// caveat says to run `brew services restart`, `caveats.rb:310`, Homebrew 7.0.21), so the same process still runs
    /// the version it started with.
    struct RunningAtUpgrade {
        let pid: Int
        let version: String
    }

    private(set) var content = Content.notRead
    private var runningAtUpgrade: [String: RunningAtUpgrade] = [:]
    /// Counts the reads started: only the latest one writes what it read.
    @ObservationIgnored private var reads = 0

    private let client: BrewClient
    private let session: BrewSession

    init(client: BrewClient, session: BrewSession) {
        self.client = client
        self.session = session
    }

    var services: [BrewService] {
        if case .read(let services) = content { services } else { [] }
    }

    var inError: [BrewService] {
        services.filter {
            if case .error = $0.status { true } else { false }
        }
    }

    /// brew names a service after the formula, without its tap (Homebrew 7.0.21): the name the list shows.
    func service(for package: BrewPackage) -> BrewService? {
        guard package.kind == .formula else { return nil }
        return services.first { $0.name == package.displayName }
    }

    func isRunningCommand(on service: BrewService) -> Bool {
        guard case .service(_, let names)? = session.runningWrite?.action else { return false }
        return names.contains(service.name)
    }

    @discardableResult
    func read() async -> [BrewService]? {
        reads += 1
        let read = reads
        let found = try? await client.services()
        // `try?` also swallows a cancellation: a module turned off writes nothing.
        guard !Task.isCancelled else { return nil }
        if read == reads {
            content = found.map(Content.read) ?? .unreadable
        }
        return found
    }

    /// Each target is checked on the services read afterwards: brew reports some refusals with exit 0 (Homebrew
    /// 7.0.21). A read that fails proves nothing.
    @discardableResult
    func run(
        _ commands: () throws -> [BrewWrite], on targets: [BrewService], isDone: (BrewService) -> Bool
    ) async -> Bool {
        let writes: [BrewWrite]
        do {
            writes = try commands()
        } catch {
            session.report(error)
            return false
        }
        var last: BrewSession.Outcome?
        for write in writes {
            last = await session.run(write)
            guard case .succeeded = last else { break }
        }
        guard !Task.isCancelled else { return false }
        let readBack = last?.didRun == true ? await read() : nil
        guard !Task.isCancelled else { return false }
        // Failed: the banner already says so. Stopped or refused: not an error.
        guard case .succeeded(let result)? = last else { return false }
        guard let readBack else {
            session.show(String(localized: "Nifto could not read the services from Homebrew."))
            return false
        }
        let undone = targets.filter { target in
            readBack.first { $0.name == target.name }.map { !isDone($0) } ?? true
        }
        guard undone.isEmpty else {
            session.show(Self.unchangedMessage(undone.map(\.name), brewSaid: result))
            return false
        }
        return true
    }

    /// brew uninstall leaves a service loaded and registered, out of sight (Homebrew 7.0.21): `brew services stop`
    /// first, which also unregisters it.
    func stopBeforeUninstall(_ targets: [BrewService]) async -> Bool {
        guard !targets.isEmpty else { return true }
        return await run(
            { [try BrewWrite.service(.stop, targets.map(\.name))] }, on: targets,
            isDone: { !$0.isLoaded && !$0.isRunning && !$0.isRegistered })
    }

    private static func unchangedMessage(_ names: [String], brewSaid result: CommandResult) -> String {
        let list = ListFormatter.localizedString(byJoining: names)
        let head =
            names.count == 1
            ? String(localized: "The service of \(list) did not change.")
            : String(localized: "The services of \(list) did not change.")
        let error = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let said = error.isEmpty ? output : error
        return said.isEmpty ? head : head + " " + said
    }

    func noteUpgrade(of packages: [BrewPackage]) {
        for package in packages {
            guard let service = service(for: package), case .running(let pid) = service.status else { continue }
            runningAtUpgrade[service.name] = RunningAtUpgrade(pid: pid, version: package.installedVersion)
        }
    }

    func runsPreviousVersion(_ service: BrewService, installedVersion: String) -> Bool {
        guard let before = runningAtUpgrade[service.name], case .running(let pid) = service.status else {
            return false
        }
        return pid == before.pid && installedVersion != before.version
    }
}
