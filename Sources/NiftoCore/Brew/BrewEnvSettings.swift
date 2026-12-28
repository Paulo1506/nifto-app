// SPDX-License-Identifier: GPL-3.0-or-later

public struct BrewEnvSettings: Sendable, Equatable {
    public let noRequireTapTrust: Bool
    public let noAutoUpdate: Bool
    /// `brew bundle install` then uninstalls what the Brewfile does not list. With `HOMEBREW_BUNDLE_INSTALL_CLEANUP`,
    /// it asks first in a terminal, and only lists it without one (`bundle/subcommand/cleanup.rb:234-243`,
    /// Homebrew 7.0.21).
    public let bundleCleanupForced: Bool
    public let noInstallFromAPI: Bool

    public static let none = Self(noRequireTapTrust: false, noAutoUpdate: false, bundleCleanupForced: false)

    public init(
        noRequireTapTrust: Bool, noAutoUpdate: Bool, bundleCleanupForced: Bool, noInstallFromAPI: Bool = false
    ) {
        self.noRequireTapTrust = noRequireTapTrust
        self.noAutoUpdate = noAutoUpdate
        self.bundleCleanupForced = bundleCleanupForced
        self.noInstallFromAPI = noInstallFromAPI
    }
}

extension BrewParser {

    /// brew prints a variable that turns something on as "NAME: set" (`system_config.rb:195-213`, Homebrew 7.0.21).
    public static func envSettings(fromConfig text: String) -> BrewEnvSettings {
        let lines = Set(text.split(whereSeparator: \.isNewline))
        func isSet(_ name: String) -> Bool { lines.contains("\(name): set") }
        return BrewEnvSettings(
            noRequireTapTrust: isSet("HOMEBREW_NO_REQUIRE_TAP_TRUST"),
            noAutoUpdate: isSet("HOMEBREW_NO_AUTO_UPDATE"),
            bundleCleanupForced: isSet("HOMEBREW_BUNDLE_FORCE_INSTALL_CLEANUP")
                || isSet("HOMEBREW_BUNDLE_INSTALL_CLEANUP"),
            noInstallFromAPI: isSet("HOMEBREW_NO_INSTALL_FROM_API"))
    }
}
