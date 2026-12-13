// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import SwiftUI

/// A service's state: a symbol and a word, never the colour alone (HIG › Color). Green only
/// for running, orange for an error (a warning); the others are secondary.
struct ServiceStateLabel: View {
    let service: BrewService

    /// On a selected row of a focused list, the row's own text colour: green or orange may not
    /// read on the accent colour, which can be green or orange itself.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
        }
        .foregroundStyle(style)
    }

    private var title: LocalizedStringResource {
        switch service.status {
        case .running: "Running"
        case .stopped: "Stopped"
        case .error: "Error"
        case .scheduled: "Scheduled"
        // Its own key: "Unknown" is already a size, feminine in French ("Inconnue").
        case .unknown: LocalizedStringResource("service.state.unknown", defaultValue: "Unknown")
        case .administrator: "Administrator"
        }
    }

    private var symbol: String {
        switch service.status {
        case .running: "circle.fill"
        case .stopped: "circle"
        case .error: "exclamationmark.triangle.fill"
        case .scheduled: "clock"
        case .unknown: "questionmark.circle"
        case .administrator: "lock.fill"
        }
    }

    private var style: AnyShapeStyle {
        if prominence == .increased { return AnyShapeStyle(.primary) }
        switch service.status {
        case .running: return AnyShapeStyle(.green)
        case .error: return AnyShapeStyle(.orange)
        case .stopped, .scheduled, .unknown, .administrator: return AnyShapeStyle(.secondary)
        }
    }
}

/// The Service group of a formula's details: its state, whether it starts with the session, and
/// the commands. HIG Toggles, macOS: "To present a single setting that can be on or off, prefer a
/// checkbox"; the commands are buttons, as in Activity Monitor.
struct ServiceSection: View {
    let model: HomebrewModule
    let row: HomebrewRow
    let service: BrewService

    var body: some View {
        Section("Service") {
            LabeledContent("Service State") { ServiceStateLabel(service: service) }
            if case .error(let code) = service.status {
                LabeledContent("Exit Code") { Text(verbatim: "\(code)").monospacedDigit() }
            }
            if let schedule = service.schedule {
                ScheduleRow(schedule: schedule)
            }
            if model.services.runsPreviousVersion(service, installedVersion: row.package.installedVersion) {
                Text("The service still runs the previous version. Restart it to use the new one.")
                    .foregroundStyle(.secondary)
            }
            switch service.status {
            case .administrator:
                AdministratorServiceNote(name: service.name)
            case .unknown:
                // Nifto cannot tell what a command would do: only the log.
                HStack {
                    Spacer()
                    ServiceLogButton(service: service, title: "Show Log")
                }
            case .running, .stopped, .error, .scheduled:
                startsWithSession
                ServiceButtons(model: model, service: service)
            }
        }
    }

    /// Under the checkbox, not in a footer the output panel could hide: what changing it does.
    private var startsWithSession: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                "Start with the session",
                isOn: Binding(
                    get: { service.isRegistered },
                    set: { model.control(.startWithSession($0), [service]) })
            )
            .toggleStyle(.checkbox)
            .disabled(model.isBusy || !BrewServiceControl.startWithSession(!service.isRegistered).applies(to: service))
            Text("Changing this option briefly restarts a running service; checking it starts a stopped service.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
    }
}

/// Start or Stop as the state calls for, Restart, and the log. Start shows when the service does
/// not run, Stop while launchd keeps it loaded: a service in error or crashing in a loop can be
/// both, and only Stop ends the loop.
private struct ServiceButtons: View {
    let model: HomebrewModule
    let service: BrewService

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if BrewServiceControl.start.applies(to: service) {
                    Button("Start") { model.control(.start, [service]) }
                        .disabled(model.isBusy)
                }
                if BrewServiceControl.stop.applies(to: service) {
                    Button("Stop") { model.control(.stop, [service]) }
                        .disabled(model.isBusy)
                }
                Button("Restart") { model.control(.restart, [service]) }
                    .disabled(model.isBusy || !BrewServiceControl.restart.applies(to: service))
                Spacer(minLength: 8)
                if model.services.isRunningCommand(on: service) {
                    ProgressView().controlSize(.small)
                }
                // The log stays at hand while a command runs.
                ServiceLogButton(service: service, title: "Show Log")
            }
            if model.session.isRunning, !model.services.isRunningCommand(on: service) {
                Text("Available when the running Homebrew command ends.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Opens the service's log in the app that opens `.log` files (Console on a Mac as it comes).
/// Dimmed, with the reason, while the service has not written one.
struct ServiceLogButton: View {
    let service: BrewService
    let title: LocalizedStringResource

    /// The service, if it has written the log shown: the context menu hides the item otherwise.
    static func existingLog(of service: BrewService) -> BrewService? {
        guard let path = service.shownLogPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return service
    }

    var body: some View {
        let url = service.shownLogPath.map { URL(filePath: $0) }
        let exists = Self.existingLog(of: service) != nil
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            Text(title)
        }
        .disabled(!exists)
        .help(exists ? Text("Opens the log of the service") : Text("The service has not written a log yet."))
    }
}

/// When a timed service runs: every so many seconds, or a cron line as brew gives it.
private struct ScheduleRow: View {
    let schedule: BrewService.Schedule

    var body: some View {
        switch schedule {
        case .interval(let seconds):
            LabeledContent("Interval") {
                Text(
                    Duration.seconds(seconds),
                    format: .units(allowed: [.days, .hours, .minutes, .seconds], width: .wide))
            }
        case .cron(let line):
            LabeledContent("Schedule") { Text(verbatim: line).monospaced() }
        }
    }
}

/// A service started with sudo: brew cannot read or change it without the administrator's
/// password, so Nifto gives the command to run in Terminal.
struct AdministratorServiceNote: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("An administrator started this service: Nifto cannot control it. To stop it, run in Terminal:")
                .fixedSize(horizontal: false, vertical: true)
            CommandToCopy(command: BrewService.administratorStopCommand(name))
        }
    }
}

extension BrewService {
    /// What stops a service started with sudo, to run in Terminal.
    static func administratorStopCommand(_ name: String) -> String { "sudo brew services stop \(name)" }
}

/// A command in monospaced type, with Copy.
struct CommandToCopy: View {
    let command: String

    var body: some View {
        HStack {
            Text(verbatim: command)
                .monospaced()
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
        }
    }
}

/// What the service group of the context menu offers for the selected rows: only the commands
/// that apply (HIG Context menus: "Hide unavailable menu items, don't dim them"). For one row the
/// titles name "the service", as Restart Service does; for several rows, as Pin counts packages,
/// they count the services each command acts on, since "the service" would name none of them.
struct ServiceMenuChoices {
    let toStart: [BrewService]
    let toStop: [BrewService]
    /// Restart and the log: for one row only.
    let toRestart: BrewService?
    let log: BrewService?
    private let isSeveral: Bool

    init(rows: [HomebrewRow]) {
        let services = rows.compactMap(\.service)
        let one = rows.count == 1 ? services.first : nil
        isSeveral = rows.count > 1
        toStart = services.filter(BrewServiceControl.start.applies)
        toStop = services.filter(BrewServiceControl.stop.applies)
        toRestart = one.flatMap { BrewServiceControl.restart.applies(to: $0) ? $0 : nil }
        log = one.flatMap(ServiceLogButton.existingLog(of:))
    }

    /// Nothing to offer: the group, and its divider, are left out.
    var isEmpty: Bool { toStart.isEmpty && toStop.isEmpty && toRestart == nil && log == nil }

    var startTitle: String {
        isSeveral
            ? String(inflecting: "Start ^[\(toStart.count) Service](inflect: true)")
            : String(localized: "Start Service")
    }

    var stopTitle: String {
        isSeveral
            ? String(inflecting: "Stop ^[\(toStop.count) Service](inflect: true)")
            : String(localized: "Stop Service")
    }
}

/// The service group of the context menu, after a divider of its own. HIG Context menus: "you
/// can use separators to group items in a context menu", and "you don't want more than about
/// three groups": the package's commands, the service's, then Uninstall.
struct ServiceMenuItems: View {
    let model: HomebrewModule
    let rows: [HomebrewRow]

    var body: some View {
        let choices = ServiceMenuChoices(rows: rows)
        if !choices.isEmpty {
            Divider()
        }
        if !choices.toStart.isEmpty {
            Button(choices.startTitle) { model.control(.start, choices.toStart) }
                .disabled(model.isBusy)
        }
        if !choices.toStop.isEmpty {
            Button(choices.stopTitle) { model.control(.stop, choices.toStop) }
                .disabled(model.isBusy)
        }
        if let service = choices.toRestart {
            Button("Restart Service") { model.control(.restart, [service]) }
                .disabled(model.isBusy)
        }
        if let service = choices.log {
            ServiceLogButton(service: service, title: "Show Service Log")
        }
    }
}

/// Services in error, under Updates in the overview: seen at launch, without choosing the
/// Services filter. HIG Layout, Best practices: "place the most important items near the top".
/// Shown only while one is in error.
struct HomebrewServicesSection: View {
    let model: HomebrewModule
    /// Chooses the Services filter with these services selected.
    let show: ([BrewService]) -> Void

    var body: some View {
        let inError = model.services.inError
        if !inError.isEmpty {
            HomebrewSection("Services") {
                HStack(spacing: 12) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: model.servicesInErrorTitle)
                            Text(verbatim: inError.map(\.name).joined(separator: ", "))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Show") { show(inError) }
                        .fixedSize()
                }
                .homebrewBox()
            }
        }
    }
}
