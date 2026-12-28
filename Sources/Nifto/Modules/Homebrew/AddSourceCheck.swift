// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

enum AddSourceCheck {
    enum Problem: Error, Equatable {
        case invalidName, coreSource, retired, alreadyAdded, credentialsInAddress, queryInAddress, invalidAddress
    }

    struct Accepted {
        let name: String
        let remote: String?
    }

    static func check(name: String, address: String, isAdded: (String) -> Bool) -> Result<Accepted, Problem> {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BrewTapName.isValid(typed) else { return .failure(.invalidName) }
        let name = BrewTapName.canonical(typed)
        guard !BrewTapName.isCoreTap(name) else { return .failure(.coreSource) }
        guard !BrewTapName.retiredOfficial.contains(name) else { return .failure(.retired) }
        guard !isAdded(name) else { return .failure(.alreadyAdded) }

        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return .success(Accepted(name: name, remote: nil)) }
        // These two first: `isValidRemote` refuses them too, without saying why.
        guard !BrewTapName.hasCredentials(address) else { return .failure(.credentialsInAddress) }
        guard !BrewTapName.hasQuery(address) else { return .failure(.queryInAddress) }
        guard BrewTapName.isValidRemote(address) else { return .failure(.invalidAddress) }
        return .success(Accepted(name: name, remote: address))
    }
}
