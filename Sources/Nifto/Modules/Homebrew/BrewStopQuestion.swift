// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// What the app asks before stopping a running brew command: the title names what stops,
/// the message what it may leave behind.
///
/// HIG (Alerts): ask only before an uncommon action that cannot be undone, with a title that
/// "clearly and succinctly describes the situation". A health check changes nothing, and a pin
/// or the analytics setting takes a fraction of a second (measured): stopped halfway, a pin
/// leaves some packages pinned, which the list shows. Trusting a source or a package is as short.
/// None of them needs a question, nor does a service command (see below).
///
/// The messages follow what brew does when interrupted: a formula gets its old version back,
/// but a cask is not rolled back, so its app may be missing or half installed.
struct BrewStopQuestion {
    let title: String
    let message: String

    init?(_ action: BrewWrite.Action) {
        switch action {
        case .upgrade(let names, let kind) where names.count == 1:
            let name = names[0]
            title = String(localized: "Stop upgrading \(name)?")
            message =
                kind == .formula
                ? String(localized: "\(name) may stay at its current version. Upgrade it again later.")
                : String(
                    localized: "If Homebrew was replacing the app, it may be missing until you upgrade \(name) again.")
        case .upgrade(_, let kind):
            title = String(localized: "Stop upgrading packages?")
            message =
                kind == .formula
                ? String(localized: "Upgraded packages stay upgraded. The others keep their current version.")
                : String(
                    localized:
                        "Upgraded packages stay upgraded. An app being replaced may be missing until you upgrade again."
                )
        case .install(let name, .formula):
            title = String(localized: "Stop installing \(name)?")
            message = String(localized: "\(name) will not be installed. You can install it again later.")
        case .install(let name, .cask):
            title = String(localized: "Stop installing \(name)?")
            message = String(
                localized:
                    "Part of \(name) may already be installed. If installing it again fails, uninstall it first.")
        case .uninstall(let names) where names.count == 1:
            let name = names[0]
            title = String(localized: "Stop uninstalling \(name)?")
            message = String(localized: "Some files of \(name) may already be removed. Uninstall it again to finish.")
        case .uninstall:
            title = String(localized: "Stop uninstalling packages?")
            message = String(
                localized: "Packages already uninstalled stay uninstalled. Uninstall the others again to finish.")
        case .cleanup:
            title = String(localized: "Stop the cleanup?")
            message = String(localized: "Files already deleted stay deleted. You can clean up again later.")
        case .autoremove:
            title = String(localized: "Stop removing unused dependencies?")
            message = String(localized: "Dependencies already removed stay removed. You can run it again later.")
        case .update:
            title = String(localized: "Stop updating Homebrew?")
            message = String(localized: "Homebrew keeps its current catalogue. You can update it again later.")
        case .addSource(let name):
            title = String(localized: "Stop adding \(name)?")
            // Interrupted, brew deletes what it was downloading, but not a source it has finished
            // downloading (`tap.rb:831-838`, Homebrew 7.0.21).
            message = String(
                localized: "The source is not kept, unless Homebrew had already finished downloading it.")
        case .removeSource(let name):
            title = String(localized: "Stop removing \(name)?")
            message = String(localized: "The source may be left partly removed. Remove it again to finish.")
        // Stopped halfway, a service command leaves the service in a state its details show once
        // read again. Quitting still asks (`HomebrewModule.quitQuestion`): `stop` may wait up to
        // 30 s, and `restart` as long as it takes.
        case .doctor, .pin, .unpin, .setAnalytics, .service, .trust, .untrust, .untrustDefaultAddress:
            return nil
        }
    }
}

/// What quitting asks while a brew command runs: the same question as Stop, said for quitting.
extension HomebrewModule {
    /// A command that may leave something half done asks first, as Stop does; one that does
    /// not (a health check), or one already stopping, is stopped without a question.
    var quitQuestion: QuitQuestion? {
        guard !session.isStopping, let write = session.runningWrite else { return nil }
        if case .service(let command, let names) = write.action { return Self.quitQuestion(for: command, names) }
        guard let question = BrewStopQuestion(write.action) else { return nil }
        return QuitQuestion(
            title: question.title,
            message: String(localized: "Nifto stops the command first, as Control-C does in Terminal, then quits.")
                + " "
                + question.message
        )
    }

    /// What quitting asks while a service command runs: `stop` may wait up to 30 s, `restart`
    /// as long as it takes. A stop cut short may leave the service running: brew sends launchd
    /// `bootout` and waits for the process to end, and removes its file only after that wait
    /// (`cli.rb`, `Cli.stop`). Any other command cut short may leave it stopped.
    private static func quitQuestion(for command: BrewServiceCommand, _ names: [String]) -> QuitQuestion {
        // French makes the verb agree with the list: one key for one name, one for several.
        let list = ListFormatter.localizedString(byJoining: names)
        let left: String
        switch command {
        case .stop, .stopKeepingRegistration:
            left =
                names.count == 1
                ? String(localized: "The service of \(list) may still be running.")
                : String(localized: "The services of \(list) may still be running.")
        case .start, .run, .restart:
            left =
                names.count == 1
                ? String(localized: "The service of \(list) may be left stopped.")
                : String(localized: "The services of \(list) may be left stopped.")
        }
        return QuitQuestion(
            title: String(localized: "Stop the service command?"),
            message: String(localized: "Nifto stops the command first, as Control-C does in Terminal, then quits.")
                + " " + left
        )
    }
}
