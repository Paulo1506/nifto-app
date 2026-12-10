// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

/// What the package details show: fields read from `brew info --json=v2`, the packages
/// brew hides, and which packages need which. Shapes copied from Homebrew 7.0.20.
@Suite("Package details")
struct BrewPackageDetailsTests {

    private static let json = """
        {
          "formulae": [
            {
              "name": "ada-url", "full_name": "ada-url", "desc": "URL parser", "homepage": null,
              "license": "Apache-2.0 OR MIT", "caveats": "  Read this.\\n  Then that.\\n",
              "dependencies": ["fmt", "simdutf"], "oldnames": ["ada"],
              "versions": {"stable": "3.4.0"},
              "installed": [{
                "version": "3.4.0", "installed_on_request": true, "time": 1796524181,
                "runtime_dependencies": [
                  {"full_name": "fmt", "version": "12.2.1", "declared_directly": true},
                  {"full_name": "icu4c@79", "version": "79.1", "declared_directly": false},
                  {"full_name": "simdutf", "version": "8.0", "declared_directly": true}
                ]
              }],
              "outdated": false, "pinned": false
            },
            {
              "name": "fmt", "full_name": "fmt", "desc": "Formatting", "homepage": null, "license": null,
              "caveats": "", "versions": {"stable": "12.2.1"},
              "installed": [{"version": "12.2.1", "installed_on_request": false, "runtime_dependencies": []}],
              "outdated": false, "pinned": false
            }
          ],
          "casks": [
            {
              "token": "android-studio", "full_token": "android-studio", "name": ["Android Studio"],
              "desc": "Tools for Android", "homepage": null,
              "version": "2026.2.3.6,rabbit3", "installed": "2026.2.2.8,rabbit2", "outdated": false,
              "pinned": true, "auto_updates": true, "bundle_short_version": "2026.2",
              "bundle_version": "AI-262.10968.63.2622.16730706", "installed_time": 1793557578,
              "caveats": null, "old_tokens": [], "depends_on": {"macos": {">=": ["12"]}, "formula": ["fmt"]}
            }
          ]
        }
        """

    private func packages() throws -> [BrewPackage] {
        try BrewParser.installedPackages(from: Data(Self.json.utf8))
    }

    @Test func readsTheDetailsOfAFormula() throws {
        let ada = try #require(try packages().first { $0.name == "ada-url" })
        #expect(ada.details.license == "Apache-2.0 OR MIT")
        #expect(ada.details.caveats == "Read this.\n  Then that.")
        #expect(ada.details.installedAt == Date(timeIntervalSince1970: 1_796_524_181))
        // brew also lists the dependencies of dependencies: only the direct ones are kept.
        #expect(ada.details.dependencies == ["fmt", "simdutf"])
        #expect(ada.details.formerNames == ["ada"])
        #expect(!ada.details.updatesItself)
    }

    @Test func emptyNotesAndLicenseAreNone() throws {
        let fmt = try #require(try packages().first { $0.name == "fmt" })
        #expect(fmt.details.license == nil)
        #expect(fmt.details.caveats == nil)
        #expect(fmt.details.installedAt == nil)
    }

    /// The app updated itself and brew's record lags behind: the app's own version is shown.
    @Test func aSelfUpdatingCaskShowsTheAppsVersion() throws {
        let studio = try #require(try packages().first { $0.kind == .cask })
        #expect(studio.details.updatesItself)
        #expect(studio.details.appVersion == "2026.2")
        #expect(studio.installedVersion == "2026.2.2.8,rabbit2")
        #expect(studio.shownVersion == "2026.2")
        #expect(studio.isPinned)
        #expect(studio.details.dependencies == ["fmt"])
        #expect(studio.details.installedAt == Date(timeIntervalSince1970: 1_793_557_578))
    }

    @Test func otherPackagesShowTheInstalledVersion() throws {
        let fmt = try #require(try packages().first { $0.name == "fmt" })
        #expect(fmt.shownVersion == "12.2.1")
    }

    /// The details' fields are not worth losing the whole list for.
    @Test func anUnexpectedDetailTypeDoesNotBreakTheList() throws {
        let json = """
            {"formulae": [{"name": "x", "full_name": "x", "desc": null, "homepage": null,
              "license": {"any_of": ["MIT"]}, "caveats": 3, "dependencies": "y", "oldnames": null,
              "versions": {"stable": "1"},
              "installed": [{"version": "1", "time": "yesterday", "runtime_dependencies": {}}]}],
             "casks": [{"token": "c", "full_token": "c", "name": ["C"], "desc": null, "homepage": null,
              "version": "1", "installed": "1", "auto_updates": "yes", "depends_on": {"formula": 3}}]}
            """
        let packages = try BrewParser.installedPackages(from: Data(json.utf8))
        let formula = try #require(packages.first { $0.kind == .formula })
        #expect(formula.details.license == nil)
        #expect(formula.details.caveats == nil)
        #expect(formula.details.installedAt == nil)
        #expect(formula.details.dependencies.isEmpty)
        let cask = try #require(packages.first { $0.kind == .cask })
        #expect(!cask.details.updatesItself)
        #expect(cask.details.dependencies.isEmpty)
    }

    @Test func notInstalledFormulaListsItsDeclaredDependencies() throws {
        let json = """
            {"formulae": [{"name": "x", "full_name": "x", "desc": null, "homepage": null,
              "dependencies": ["y", "z"], "versions": {"stable": "1"}, "installed": []}], "casks": []}
            """
        let package = try #require(try BrewParser.installedPackages(from: Data(json.utf8)).first)
        #expect(package.details.dependencies == ["y", "z"])
    }

    // MARK: Hidden packages

    @Test func findsListedPackagesMissingFromTheLoad() throws {
        let loaded = try packages()
        let listed = ["ada", "fmt", "getsentry/tools/sentry-cli", "getsentry/tools/sentry-wizard"]
        let formulae =
            loaded.filter { $0.kind == .formula }
            + [package("getsentry/tools/sentry-wizard")]
        // "ada" is ada-url's former name: its folder in the Cellar may keep it.
        #expect(
            BrewHiddenPackage.missingNames(listed: listed, loaded: formulae) == ["getsentry/tools/sentry-cli"])
    }

    @Test func comparesShortNames() {
        let loaded = [package("user/tap/tool")]
        #expect(BrewHiddenPackage.missingNames(listed: ["tool"], loaded: loaded).isEmpty)
        #expect(BrewHiddenPackage.missingNames(listed: ["other/tap/tool"], loaded: loaded).isEmpty)
    }

    @Test func readsBrewsReason() {
        let text = """
            Error: Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.
            Run `brew trust --formula getsentry/tools/sentry` or `brew trust getsentry/tools` to trust it.
            """
        #expect(
            BrewParser.errorReason(from: "Warning: something\n" + text)
                == """
                Refusing to load formula getsentry/tools/sentry from untrusted tap getsentry/tools.
                Run `brew trust --formula getsentry/tools/sentry` or `brew trust getsentry/tools` to trust it.
                """)
        #expect(BrewParser.errorReason(from: "Warning: only a warning") == nil)
        #expect(BrewParser.errorReason(from: "") == nil)
    }

    /// A renamed formula's folder in the Cellar may keep its former name: measured too.
    @Test func measuresTheFolderOfAFormerName() throws {
        let prefix = FileManager.default.temporaryDirectory.appending(path: "nifto-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let keg = prefix.appending(path: "Cellar/ada/3.4.0")
        try FileManager.default.createDirectory(at: keg, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10_000).write(to: keg.appending(path: "lib"))
        let client = BrewClient(executable: prefix.appending(path: "bin/brew"))

        let renamed = BrewPackage(
            kind: .formula, name: "ada-url", displayName: "ada-url", summary: nil, installedVersion: "3.4.0",
            latestVersion: nil, isOutdated: false, isPinned: false, installedOnRequest: true, homepage: nil,
            details: BrewPackageDetails(formerNames: ["ada"]))
        #expect(client.diskUsage(of: renamed) >= 10_000)
        #expect(client.diskUsage(of: package("ada-url")) == 0)
    }

    // MARK: Used by

    @Test func mapsEachPackageToThoseThatNeedIt() throws {
        let packages = try packages()
        let dependents = BrewDependencyLookup(packages).dependents(in: packages)
        #expect(dependents["fmt"] == ["ada-url", "android-studio"])
        #expect(dependents["simdutf"] == ["ada-url"])
        #expect(dependents["ada-url"] == nil)
    }

    /// A dependency written with its tap still points to the installed package, and back.
    @Test func matchesDependenciesWithOrWithoutTheirTap() {
        let tool = package("user/tap/tool")
        let app = package("app", dependencies: ["tool"])
        let other = package("other", dependencies: ["user/tap/tool"])
        let packages = [tool, app, other]
        #expect(BrewDependencyLookup(packages).dependents(in: packages)["user/tap/tool"] == ["app", "other"])
    }

    /// With a core "x" and a tap's "x" both installed, a name with its tap finds the tap's,
    /// a name without finds core's: "Depends on" and "Used by" agree.
    @Test func theExactNameWinsOverTheShortName() {
        let core = package("x")
        let tapped = package("user/tap/x")
        let usesCore = package("a", dependencies: ["x"])
        let usesTap = package("b", dependencies: ["user/tap/x"])
        let packages = [tapped, core, usesCore, usesTap]
        let lookup = BrewDependencyLookup(packages)

        #expect(lookup.package(named: "x")?.name == "x")
        #expect(lookup.package(named: "user/tap/x")?.name == "user/tap/x")
        #expect(lookup.package(named: "other/tap/x") != nil)
        #expect(lookup.package(named: "y") == nil)
        let dependents = lookup.dependents(in: packages)
        #expect(dependents["x"] == ["a"])
        #expect(dependents["user/tap/x"] == ["b"])
    }

    private func package(_ name: String, dependencies: [String] = []) -> BrewPackage {
        BrewPackage(
            kind: .formula, name: name, displayName: name, summary: nil, installedVersion: "1",
            latestVersion: "1", isOutdated: false, isPinned: false, installedOnRequest: true, homepage: nil,
            details: BrewPackageDetails(dependencies: dependencies))
    }
}
