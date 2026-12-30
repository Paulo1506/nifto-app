// SPDX-License-Identifier: GPL-3.0-or-later

public struct BrewInstallFacts: Sendable {
    public let fullName: String
    public let isDisabled: Bool
    public let isForThisMac: Bool
    public let conflictsWith: [String]
    public let mayAskForPassword: Bool
    public let appNames: [String]

    public init(
        fullName: String, isDisabled: Bool = false, isForThisMac: Bool = true, conflictsWith: [String] = [],
        mayAskForPassword: Bool = false, appNames: [String] = []
    ) {
        self.fullName = fullName
        self.isDisabled = isDisabled
        self.isForThisMac = isForThisMac
        self.conflictsWith = conflictsWith
        self.mayAskForPassword = mayAskForPassword
        self.appNames = appNames
    }
}
