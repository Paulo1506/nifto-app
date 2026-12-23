// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation

/// The packages brew can update, beside the Homebrew module, which reads them with the packages.
@Observable
final class UpdatesStore {
    private enum Content {
        case read([BrewOutdatedPackage])
        /// `brew outdated` failed, or a read before it in the same reload did: the packages may have updates.
        case unreadable
    }

    private var content = Content.read([])
    /// The message this store put in the banner, to remove it once it is no longer true.
    @ObservationIgnored private var message: String?

    private let session: BrewSession

    init(session: BrewSession) {
        self.session = session
    }

    var packages: [BrewOutdatedPackage] {
        if case .read(let packages) = content { packages } else { [] }
    }

    var areUnreadable: Bool {
        if case .unreadable = content { true } else { false }
    }

    func show(_ packages: [BrewOutdatedPackage]) {
        content = .read(packages)
        removeMessage()
    }

    /// The list from before goes: it may name packages upgraded since.
    func showUnreadable() {
        content = .unreadable
        removeMessage()
    }

    /// Also says why in the banner, unless it shows another error (e.g. that of the command that led to this read).
    func showUnreadable(because error: any Error) {
        showUnreadable()
        guard session.errorMessage == nil else { return }
        session.reportRead(error, String(localized: "Nifto could not read the list of updates from Homebrew."))
        message = session.errorMessage
    }

    private func removeMessage() {
        if let message, session.errorMessage == message { session.dismissError() }
        message = nil
    }
}
