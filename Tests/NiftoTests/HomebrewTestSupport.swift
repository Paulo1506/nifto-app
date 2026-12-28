// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport

@testable import Nifto

// What the Homebrew test suites share: the module on a fake brew, and that brew's answers.

/// A module that runs `brew` instead of Homebrew. Its automatic check never runs: only `start()` begins it.
func makeModule(_ brew: FakeBrew) -> HomebrewModule {
    HomebrewModule(client: BrewClient(executable: brew.url), defaults: noSettings)
}

/// Settings in a folder that does not exist, so that no test can reach the user's.
private let noSettings: UserDefaults = {
    guard let defaults = UserDefaults(suiteName: "/nonexistent/nifto-tests") else {
        fatalError("UserDefaults refused a path as a suite name")
    }
    return defaults
}()

/// The same, once it has read the installed and outdated packages.
func loadedModule(_ brew: FakeBrew) async -> HomebrewModule {
    let module = makeModule(brew)
    module.reload()
    await module.waitUntilIdle()
    return module
}

/// The formula most tests act on, installed and outdated in `BrewScript.wgetOutdated`.
let wget = BrewPackageRef(name: "wget", kind: .formula)

/// Shell code for a `FakeBrew`, answering as brew does.
enum BrewScript {
    /// Answers the read commands like a real brew with one outdated formula (wget).
    /// `extra` handles the other subcommands (`case` branches); `before` runs first, to
    /// answer some calls differently (it must `exit` when it answers).
    static func wgetOutdated(_ extra: String = "", before: String = "") -> String {
        before + "\n" + #"""
            case "$1" in
            --version) echo 'Homebrew 4.6.0' ;;
            info) echo '{"formulae": [{"name": "wget", "full_name": "wget", "desc": "Downloader", "homepage": null,
              "versions": {"stable": "1.25"}, "installed": [{"version": "1.24", "installed_on_request": true}],
              "outdated": true, "pinned": false}], "casks": []}' ;;
            outdated) echo '{"formulae": [{"name": "wget", "installed_versions": ["1.24"],
              "current_version": "1.25", "pinned": false}], "casks": []}' ;;
            """# + extra + "\nesac"
    }

    /// A formula record for `info`, installed or not.
    static func formula(_ name: String, installed: Bool) -> String {
        let versions = installed ? #"[{"version": "1", "installed_on_request": true}]"# : "[]"
        return #"{"name": "\#(name)", "full_name": "\#(name)", "desc": "Async I/O lib", "homepage": null, "#
            + #""versions": {"stable": "1"}, "installed": \#(versions), "outdated": false, "pinned": false}"#
    }
}

extension UninstallPlan.Dependent {
    static func formula(_ name: String) -> Self {
        Self(ref: BrewPackageRef(name: name, kind: .formula), displayName: BrewPackageRef.shortName(name))
    }
}
