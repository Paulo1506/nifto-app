// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

/// Checks the name and the address typed to add a source, before brew runs. brew may refuse others itself.
enum AddSourceCheck {
    enum Problem: Error, Equatable {
        case invalidName, coreSource, retired, alreadyAdded, credentialsInAddress, queryInAddress, invalidAddress
    }

    struct Accepted {
        /// As brew lists it: "user/repo", lowercased.
        let name: String
        /// nil: the default address, on GitHub.
        let remote: String?
    }

    /// The first problem found, the name before the address. Spaces around both are dropped, and an empty address
    /// means none. `isAdded` gets the name as brew lists it.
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
