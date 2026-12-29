// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Observation

@Observable
final class UpdatesStore {
    private enum Content {
        case read([BrewOutdatedPackage])
        /// `brew outdated` failed, or a read before it in the same reload did: the packages may have updates.
        case unreadable
    }

    private var content = Content.read([])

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
        session.noteSuccess(of: .updates)
    }

    /// The list from before goes: it may name packages upgraded since.
    func showUnreadable() {
        content = .unreadable
        session.removeFailure(of: .updates)
    }

    func showUnreadable(because error: any Error) {
        showUnreadable()
        session.reportRepeatedRead(.updates, error)
    }
}
