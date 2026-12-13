// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation

/// The formulae's services, beside the Homebrew module: what the Services filter, a
/// formula's Service group and the overview read, and the work behind their commands. The
/// module starts that work as its own tasks, so turning it off stops it.
@Observable
final class ServicesStore {
    enum Content {
        /// Not read yet: the Services filter shows a spinner.
        case notRead
        case read([BrewService])
        /// brew's answer could not be read: the Services filter says so.
        case unreadable
    }

    /// A service running when its formula was upgraded: brew does not restart it (no service
    /// call in `upgrade.rb`; its caveat says to run `brew services restart`, `caveats.rb`), so
    /// the same process still runs the version it started with.
    struct RunningAtUpgrade {
        let pid: Int
        /// The formula's installed version when the upgrade started.
        let version: String
    }

    private(set) var content = Content.notRead
    private var runningAtUpgrade: [String: RunningAtUpgrade] = [:]
    /// Counts the reads started: only the latest one writes what it read.
    @ObservationIgnored private var reads = 0

    private let client: BrewClient
    /// The module's session: service commands run there, one at a time with the others.
    private let session: BrewSession

    init(client: BrewClient, session: BrewSession) {
        self.client = client
        self.session = session
    }

    var services: [BrewService] {
        if case .read(let services) = content { services } else { [] }
    }

    /// The services in error, which the overview names.
    var inError: [BrewService] {
        services.filter {
            if case .error = $0.status { true } else { false }
        }
    }

    /// The service of an installed formula. brew names a service after the formula, without its
    /// tap: the name the list shows.
    func service(for package: BrewPackage) -> BrewService? {
        guard package.kind == .formula else { return nil }
        return services.first { $0.name == package.displayName }
    }

    /// A command on this service is running now: its details show a spinner.
    func isRunningCommand(on service: BrewService) -> Bool {
        guard case .service(_, let names)? = session.runningWrite?.action else { return false }
        return names.contains(service.name)
    }

    /// Reads the services, and returns them (nil: unreadable, or cancelled). Quiet on failure:
    /// the Services filter says they could not be read. A read that started before another one
    /// ended does not write what it read: the newer one is fresher. It still returns it.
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

    /// Runs service commands through the session, stopping at the first that does not succeed,
    /// then reads the services again and checks each target with `isDone`, on that read even if
    /// another one started meanwhile. One not as asked, or missing from the read: the banner says
    /// so with brew's own message, as brew reports some refusals with exit 0. A read that fails
    /// proves nothing: the banner says the services could not be read. Returns whether every
    /// target is as asked.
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

    /// brew uninstall leaves a service loaded and registered, out of sight: `brew services
    /// stop` first, which also unregisters it. Whether the uninstall may go on: every service
    /// read back stopped and unregistered.
    func stopBeforeUninstall(_ targets: [BrewService]) async -> Bool {
        guard !targets.isEmpty else { return true }
        return await run(
            { [try BrewWrite.service(.stop, targets.map(\.name))] }, on: targets,
            isDone: { !$0.isLoaded && !$0.isRunning && !$0.isRegistered })
    }

    /// "The service of colima did not change.", then what brew printed: its warning, or else its
    /// output ("Service `colima` already started…").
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

    /// Notes which of these formulae have a running service, before they are upgraded.
    func noteUpgrade(of packages: [BrewPackage]) {
        for package in packages {
            guard let service = service(for: package), case .running(let pid) = service.status else { continue }
            runningAtUpgrade[service.name] = RunningAtUpgrade(pid: pid, version: package.installedVersion)
        }
    }

    /// The service still runs the process started before its formula was upgraded: the same
    /// process, and a new version installed since.
    func runsPreviousVersion(_ service: BrewService, installedVersion: String) -> Bool {
        guard let before = runningAtUpgrade[service.name], case .running(let pid) = service.status else {
            return false
        }
        return pid == before.pid && installedVersion != before.version
    }
}
