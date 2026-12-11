// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// What the app asks before stopping a running brew command: the title names what stops,
/// the message what it may leave behind.
///
/// HIG (Alerts): ask only before an uncommon action that cannot be undone, with a title that
/// "clearly and succinctly describes the situation". A health check changes nothing, and a pin
/// or the analytics setting takes a fraction of a second (measured): stopped halfway, a pin
/// leaves some packages pinned, which the list shows. None of them needs a question.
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
        case .doctor, .pin, .unpin, .setAnalytics:
            return nil
        }
    }
}
