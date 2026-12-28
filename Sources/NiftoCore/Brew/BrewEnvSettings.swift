// SPDX-License-Identifier: GPL-3.0-or-later

/// The Homebrew settings Nifto takes into account, as the user set them in a `brew.env` file.
/// Nifto reads them and never changes them.
public struct BrewEnvSettings: Sendable, Equatable {
    /// `HOMEBREW_NO_REQUIRE_TAP_TRUST`: brew loads packages from sources the user did not trust.
    public let noRequireTapTrust: Bool
    /// `HOMEBREW_NO_AUTO_UPDATE`: brew does not update itself before other commands.
    public let noAutoUpdate: Bool
    /// `HOMEBREW_BUNDLE_FORCE_INSTALL_CLEANUP` or `HOMEBREW_BUNDLE_INSTALL_CLEANUP`: `brew bundle install` then
    /// looks for what the Brewfile does not list. The first uninstalls it without asking; the second asks in a
    /// terminal, and only lists it without one (`bundle/subcommand/install.rb:46-53`,
    /// `bundle/subcommand/cleanup.rb:233-243`, `ask.rb:11-16`, Homebrew 7.0.21).
    public let bundleCleanupForced: Bool
    /// `HOMEBREW_NO_INSTALL_FROM_API`: `brew update` leaves the catalogue alone, so its date no longer says when
    /// Homebrew was updated (`cmd/update.sh:1086-1124`, Homebrew 7.0.22).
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

    /// Reads `brew config`. A variable counts when its line is exactly "NAME: set", which is how brew prints one that
    /// turns something on (`system_config.rb:195-213`, Homebrew 7.0.21).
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
