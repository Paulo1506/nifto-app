// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Synchronization
import Testing

@testable import NiftoCore

@Suite("BrewParser")
struct BrewParserTests {

    @Test func parsesInstalledFormulaeAndCasks() throws {
        let json = """
            {
              "formulae": [
                {
                  "name": "zstd", "full_name": "zstd", "desc": "Compression", "homepage": "https://facebook.github.io/zstd/",
                  "versions": {"stable": "1.6.0"},
                  "installed": [{"version": "1.5.7", "installed_on_request": false}],
                  "outdated": true, "pinned": false
                },
                {
                  "name": "deno", "full_name": "deno", "desc": null, "homepage": null,
                  "versions": {"stable": "3.0.0"},
                  "installed": [{"version": "3.0.0", "installed_on_request": true}],
                  "outdated": false, "pinned": true
                }
              ],
              "casks": [
                {
                  "token": "android-studio", "full_token": "android-studio", "name": ["Android Studio"],
                  "desc": "Tools for Android", "homepage": "https://developer.android.com/studio/",
                  "version": "2026.2.2.11", "installed": "2026.2.2.8", "outdated": false
                }
              ]
            }
            """
        let packages = try BrewParser.installedPackages(from: Data(json.utf8))

        #expect(packages.map(\.displayName) == ["Android Studio", "deno", "zstd"])

        let zstd = try #require(packages.first { $0.name == "zstd" })
        #expect(zstd.kind == .formula)
        #expect(zstd.installedVersion == "1.5.7")
        #expect(zstd.latestVersion == "1.6.0")
        #expect(zstd.isOutdated)
        #expect(!zstd.installedOnRequest)

        let deno = try #require(packages.first { $0.name == "deno" })
        #expect(deno.isPinned)
        #expect(deno.summary == nil)
        #expect(deno.homepage == nil)

        let studio = try #require(packages.first { $0.kind == .cask })
        #expect(studio.name == "android-studio")
        #expect(studio.installedVersion == "2026.2.2.8")
        #expect(studio.installedOnRequest)
    }

    /// A homepage comes from the formula or cask (third-party taps included) and is opened
    /// on click: only web links are kept, never `file:` or another app's URL scheme.
    @Test func keepsOnlyWebHomepages() throws {
        func homepage(_ value: String) throws -> URL? {
            let json = """
                {"formulae": [], "casks": [{"token": "app", "full_token": "app", "name": null, "desc": null,
                  "homepage": "\(value)", "version": "1", "installed": "1", "outdated": false}]}
                """
            return try BrewParser.installedPackages(from: Data(json.utf8)).first?.homepage
        }
        #expect(try homepage("https://example.com")?.absoluteString == "https://example.com")
        #expect(try homepage("http://example.com")?.absoluteString == "http://example.com")
        #expect(try homepage("file:///Applications/Calculator.app") == nil)
        #expect(try homepage("x-apple.systempreferences:com.apple.preference.security") == nil)
        #expect(try homepage("not a url") == nil)
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: BrewParser.ParseError.invalidJSON(details: "not valid JSON")) {
            try BrewParser.installedPackages(from: Data("Error: oops".utf8))
        }
    }

    @Test func reportsWhichFieldIsMissing() {
        #expect(throws: BrewParser.ParseError.invalidJSON(details: "missing casks at ")) {
            try BrewParser.installedPackages(from: Data(#"{"formulae": []}"#.utf8))
        }
    }

    /// A formula can have several versions installed side by side; brew lists the one in
    /// use last.
    @Test func usesTheLastInstalledVersion() throws {
        let json = """
            {"formulae": [{"name": "node", "full_name": "node", "desc": null, "homepage": null,
              "versions": {"stable": "25.0.0"},
              "installed": [{"version": "24.0.0", "installed_on_request": false},
                            {"version": "25.0.0", "installed_on_request": true}],
              "outdated": false, "pinned": false}], "casks": []}
            """
        let node = try #require(try BrewParser.installedPackages(from: Data(json.utf8)).first)
        #expect(node.installedVersion == "25.0.0")
        #expect(node.installedOnRequest)
    }

    /// When brew changes a field's type, the error names the field to fix.
    @Test func reportsWhichFieldHasTheWrongType() {
        #expect(throws: BrewParser.ParseError.invalidJSON(details: "wrong type at formulae")) {
            try BrewParser.installedPackages(from: Data(#"{"formulae": "none", "casks": []}"#.utf8))
        }
    }

    @Test func parsesOutdated() throws {
        let json = """
            {
              "formulae": [{
                "name": "node",
                "installed_versions": ["24.1.0"],
                "current_version": "25.0.0",
                "pinned": true,
                "pinned_version": "24.1.0"
              }],
              "casks": [{"name": "firefox", "installed_versions": ["140.0"], "current_version": "141.0"}]
            }
            """
        let outdated = try BrewParser.outdatedPackages(from: Data(json.utf8))
        #expect(outdated.count == 2)
        #expect(outdated[0].name == "firefox")
        #expect(outdated[0].kind == .cask)
        #expect(outdated[1].currentVersion == "25.0.0")
        #expect(outdated[1].isPinned)
    }

    /// `brew upgrade` skips a pinned cask: it must not count as an update to install.
    @Test func readsAPinnedCaskInOutdated() throws {
        let json = """
            {"formulae": [], "casks": [{"name": "firefox", "installed_versions": ["140.0"],
              "current_version": "141.0", "pinned": true, "pinned_version": "140.0"}]}
            """
        #expect(try BrewParser.outdatedPackages(from: Data(json.utf8)).first?.isPinned == true)
    }

    @Test func parsesEmptyOutdated() throws {
        let outdated = try BrewParser.outdatedPackages(from: Data(#"{"formulae": [], "casks": []}"#.utf8))
        #expect(outdated.isEmpty)
    }

    @Test func parsesSearchOutput() {
        let text = "==> Formulae\nwget\nwget2\n\nwgetpaste\n"
        #expect(BrewParser.names(from: text) == ["wget", "wget2", "wgetpaste"])
    }

    /// `brew search --desc` (Homebrew 7.0.20, output not to a terminal): a header, then
    /// "name: description"; casks add their app names in parentheses, and a cask without a
    /// description says so. Only the name is kept: details come from `brew info`.
    @Test func parsesDescriptionSearchOutput() {
        let formulae = "==> Formulae\nbriss: Crop PDF files\nsentry-cli: Command-line utility to interact with Sentry\n"
        #expect(BrewParser.descriptionSearchNames(from: formulae) == ["briss", "sentry-cli"])

        let casks = """
            ==> Casks
            visual-studio-code: (Microsoft Visual Studio Code, VS Code) Open-source code editor
            font-piazzolla: (Piazzolla) [no description]
            user/tap/thing: A thing: with a colon

            """
        #expect(
            BrewParser.descriptionSearchNames(from: casks) == [
                "visual-studio-code", "font-piazzolla", "user/tap/thing",
            ])
    }

    /// Each search gets its share: names first, then what only the descriptions found, each
    /// cut to the limit after leaving out what is not wanted (installed packages).
    @Test func eachSearchGetsItsShareOfTheResults() {
        let matches = BrewSearchMatches(
            byName: BrewSearchResults(formulae: ["a", "b", "c", "d"], casks: []),
            byDescription: BrewSearchResults(formulae: ["b", "x", "y", "z"], casks: ["k"]))
        #expect(matches.first(2, of: .formula) { $0 != "a" } == ["b", "c", "x", "y"])
        #expect(matches.first(2, of: .cask) { _ in true } == ["k"])
        #expect(matches.all(.formula) == ["a", "b", "c", "d", "x", "y", "z"])
        #expect(matches.count(of: .formula) { $0 != "a" } == 6)
    }

    /// The name search writes a tap's formula with its tap, the description search by its short
    /// name when it is unique (`brew search --formula sentry` lists getsentry/tools/sentry-wizard,
    /// `--desc` lists sentry-wizard): one package, counted and fetched once.
    @Test func aTapFormulaBothSearchesFindIsOneMatch() {
        let matches = BrewSearchMatches(
            byName: BrewSearchResults(formulae: ["getsentry/tools/sentry-wizard"], casks: []),
            byDescription: BrewSearchResults(formulae: ["sentry-wizard", "sentry-cli"], casks: []))
        #expect(matches.all(.formula) == ["getsentry/tools/sentry-wizard", "sentry-cli"])
        #expect(matches.first(5, of: .formula) { _ in true } == ["getsentry/tools/sentry-wizard", "sentry-cli"])
        #expect(matches.count(of: .formula) { _ in true } == 2)
    }

    /// A line that does not start with a package name (a warning, a hint) is not a result.
    @Test func descriptionSearchSkipsLinesThatAreNotPackages() {
        let text = "==> Formulae\nWarning: something changed\nnot a name: text\nnocolon\nqpdf: Tools for PDF\n"
        #expect(BrewParser.descriptionSearchNames(from: text) == ["qpdf"])
    }

    @Test func parsesCleanupPreview() {
        let text = """
            Would remove: /opt/homebrew/Cellar/node/24.0.0 (2,000 files, 80MB)
            Would remove: /Users/me/Library/Caches/Homebrew/node--24.0.0.bottle.tar.gz (20MB)
            ==> This operation would free approximately 100MB of disk space.
            """
        let preview = BrewParser.cleanupPreview(from: text)
        #expect(preview.itemCount == 2)
        #expect(preview.freedSpace == "100MB")
        // The confirmation names each old version with its size, and counts the downloads.
        #expect(preview.oldVersions.map(\.path) == ["/opt/homebrew/Cellar/node/24.0.0"])
        #expect(preview.oldVersions.first?.size == "80MB")
        #expect(preview.oldVersions.first?.oldVersion?.name == "node")
        #expect(preview.oldVersions.first?.oldVersion?.version == "24.0.0")
        #expect(preview.cachedFiles.map(\.size) == ["20MB"])
    }

    /// A path may hold spaces and brackets: the size is the last bracketed part.
    @Test func cleanupItemKeepsAPathWithBrackets() {
        let text = "Would remove: /opt/homebrew/Caskroom/my app (beta)/2.0 (3 files, 1.1GB)"
        let item = BrewParser.cleanupPreview(from: text).items.first
        #expect(item?.path == "/opt/homebrew/Caskroom/my app (beta)/2.0")
        #expect(item?.size == "1.1GB")
        #expect(item?.oldVersion?.name == "my app (beta)")
    }

    /// A cask lists where its apps go, to measure them before an uninstall. Other artifact
    /// kinds have other shapes and must not break the parsing.
    @Test func readsTheAppsOfACask() throws {
        let json = #"""
            {"formulae": [], "casks": [{"token": "android-studio", "full_token": "android-studio",
              "name": ["Android Studio"], "desc": null, "homepage": null, "version": "1", "installed": "1",
              "artifacts": [{"uninstall": [{"quit": "com.google.android.studio"}]},
                {"app": ["Android Studio.app"], "target": "/Applications/Android Studio.app"},
                {"binary": ["/Applications/Android Studio.app/Contents/MacOS/studio"]},
                {"app": ["One.app", "Two.app", {"target": "Renamed.app"}]}]}]}
            """#
        let cask = try #require(try BrewParser.installedPackages(from: Data(json.utf8)).first)
        #expect(
            cask.appPaths == ["/Applications/Android Studio.app", "/Applications/One.app", "/Applications/Two.app"])
    }

    @Test func parsesEmptyCleanupPreview() {
        let preview = BrewParser.cleanupPreview(from: "")
        #expect(preview.itemCount == 0)
        #expect(preview.freedSpace == nil)
    }

    @Test func parsesAutoremovePreview() {
        let text = """
            ==> Would autoremove 2 unneeded formulae:
            libyaml
            python@3.12
            """
        #expect(BrewParser.autoremovePreview(from: text) == ["libyaml", "python@3.12"])
        #expect(BrewParser.autoremovePreview(from: "").isEmpty)
    }

    @Test func autoremoveIgnoresOtherSections() {
        let text = """
            ==> Would autoremove 1 unneeded formula:
            libyaml
            ==> Caveats
            Something unrelated
            """
        #expect(BrewParser.autoremovePreview(from: text) == ["libyaml"])
    }

    // MARK: Analytics (plain text, as printed by Homebrew 7.0.20)

    static let analyticsOn = "InfluxDB analytics are enabled.\nGoogle Analytics were destroyed.\n"
    static let analyticsOff = "InfluxDB analytics are disabled.\nGoogle Analytics were destroyed.\n"
    static let config =
        "HOMEBREW_VERSION: 7.0.20\nORIGIN: https://github.com/Homebrew/brew\nHOMEBREW_PREFIX: /opt/homebrew\n"

    @Test func readsTheAnalyticsState() {
        #expect(
            BrewParser.analytics(state: Self.analyticsOn, config: Self.config)
                == .on)
        #expect(
            BrewParser.analytics(state: Self.analyticsOff, config: Self.config) == .off)
    }

    /// `brew config` lists the variable when it is set, also from a brew.env file: brew then
    /// keeps analytics off whatever `brew analytics on` records.
    @Test func seesAVariableThatKeepsAnalyticsOff() {
        let config = Self.config + "HOMEBREW_NO_ANALYTICS: set\n"
        #expect(
            BrewParser.analytics(state: Self.analyticsOff, config: config)
                == .keptOffByVariable)
    }

    /// Plain text can change wording: an answer Nifto does not know is no answer, not "off".
    @Test func anUnknownAnalyticsAnswerIsNoAnswer() {
        #expect(BrewParser.analytics(state: "Analytics: maybe\n", config: Self.config) == nil)
        #expect(BrewParser.analytics(state: "", config: Self.config) == nil)
    }
}

@Suite("BrewValidation")
struct BrewValidationTests {

    @Test(arguments: ["wget", "python@3.12", "homebrew/cask/firefox", "c++-tools", "node_exporter"])
    func acceptsPackageNames(_ name: String) {
        #expect(BrewValidation.isValidPackageName(name))
    }

    @Test(arguments: [
        "", "--force", "-v", "rm -rf", "a;b", "name$(x)", "ü", "./local", "../up", "a/../b", "formula.rb",
        // Refused only by the leading-dot rule.
        ".x", "./a/b",
        "cask.json", "/opt/x", "user/tap", "a/b/c/d", "user//name", "name/", String(repeating: "a", count: 201),
    ])
    func refusesUnsafePackageNames(_ name: String) {
        #expect(!BrewValidation.isValidPackageName(name))
    }

    @Test func validatesSearchQueries() {
        #expect(BrewValidation.isValidSearchQuery("visual studio"))
        #expect(BrewValidation.isValidSearchQuery(" wget "))
        #expect(!BrewValidation.isValidSearchQuery("a"))
        #expect(!BrewValidation.isValidSearchQuery("--desc"))
        #expect(!BrewValidation.isValidSearchQuery("a|b"))
    }

    @Test func detectsFailureHints() {
        #expect(
            BrewFailureHint.detect(in: "sudo: a terminal is required to read the password")
                == .needsAdministratorPassword)
        #expect(
            BrewFailureHint.detect(in: "Error: Refusing to uninstall openssl because it is required by curl")
                == .requiredByOtherPackages)
        #expect(BrewFailureHint.detect(in: "Error: No available formula with the name \"nope\".") == .notFound)
        #expect(BrewFailureHint.detect(in: "Error: something else") == nil)
    }
}

@Suite("BrewClient")
struct BrewClientTests {

    @Test func locatesAppleSiliconFirst() {
        let client = BrewClient.locate { _ in true }
        #expect(client?.executable.path == "/opt/homebrew/bin/brew")
    }

    @Test func fallsBackToIntelLocation() {
        let client = BrewClient.locate { $0 == "/usr/local/bin/brew" }
        #expect(client?.executable.path == "/usr/local/bin/brew")
    }

    @Test func returnsNilWithoutBrew() {
        #expect(BrewClient.locate { _ in false } == nil)
    }

    @Test func environmentDisablesInteractivity() {
        let env = BrewClient(executable: URL(fileURLWithPath: "/opt/homebrew/bin/brew")).environment
        #expect(env["PATH"]?.hasPrefix("/opt/homebrew/bin:") == true)
        #expect(env["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        #expect(env["NONINTERACTIVE"] == "1")
    }

    /// `brew update` fetches Homebrew's git repository: its FETCH_HEAD dates the last update.
    /// The repository is the prefix on Apple Silicon, `<prefix>/Homebrew` on Intel.
    @Test(arguments: [".git", "Homebrew/.git"])
    func lastUpdateReadsTheRepositoryFetchDate(_ gitFolder: String) throws {
        let prefix = FileManager.default.temporaryDirectory.appending(path: "brew-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let client = BrewClient(executable: prefix.appending(path: "bin/brew"))
        #expect(client.lastUpdate == nil)

        let git = prefix.appending(path: gitFolder)
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Data().write(to: git.appending(path: "FETCH_HEAD"))
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: git.appending(path: "FETCH_HEAD").path)

        #expect(client.lastUpdate == date)
    }

    /// The size shown before an uninstall: the package's folder plus a cask's apps.
    @Test func diskUsageCountsThePackageFolderAndTheApps() throws {
        let prefix = FileManager.default.temporaryDirectory.appending(path: "brew-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let cellar = prefix.appending(path: "Caskroom/tool/1.0")
        let app = prefix.appending(path: "Apps/Tool.app/Contents")
        for folder in [cellar, app] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data(count: 100_000).write(to: cellar.appending(path: "file"))
        try Data(count: 300_000).write(to: app.appending(path: "binary"))
        let package = BrewPackage(
            kind: .cask, name: "tool", displayName: "Tool", summary: nil, installedVersion: "1.0",
            latestVersion: nil, isOutdated: false, isPinned: false, installedOnRequest: true, homepage: nil,
            appPaths: [prefix.appending(path: "Apps/Tool.app").path])
        let client = BrewClient(executable: prefix.appending(path: "bin/brew"))

        let size = client.diskUsage(of: package)

        // Allocated size: at least the bytes written, rounded up to whole disk blocks.
        #expect(size >= 400_000 && size < 500_000)
        #expect(DiskUsage.size(of: prefix.appending(path: "missing")) == 0)
    }
}

@Suite("CommandRunner", .timeLimit(.minutes(1)))
struct CommandRunnerTests {

    @Test func collectsOutputAndExitCode() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo out; echo err >&2; exit 3"]
        )
        #expect(result.exitCode == 3)
        #expect(result.standardOutput == "out\n")
        #expect(result.standardError == "err\n")
    }

    @Test func streamsOutput() async throws {
        let chunks = Chunks()
        _ = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/echo"),
            arguments: ["hello"],
            onOutput: { chunks.add($0) }
        )
        #expect(chunks.joined == "hello\n")
    }

    /// brew writes its errors and many progress lines to stderr: they must reach the
    /// output panel too, not only the final result.
    @Test func streamsStandardErrorToo() async throws {
        let chunks = Chunks()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo problem >&2"],
            onOutput: { chunks.add($0) }
        )
        #expect(result.standardError == "problem\n")
        #expect(chunks.joined == "problem\n")
    }

    /// brew gets its own environment (PATH, no auto-update, no colors…): it must reach the process.
    @Test func appliesTheGivenEnvironment() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"printf '%s' "$NIFTO_TEST_VALUE""#],
            environment: ["NIFTO_TEST_VALUE": "from-the-caller"]
        )
        #expect(result.standardOutput == "from-the-caller")
    }

    /// A command that asks a question must get end-of-file at once, not wait forever for
    /// keyboard input that a menu bar app can never give.
    @Test func standardInputIsTheNullDevice() async throws {
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "test /dev/stdin -ef /dev/null"]
        )
        #expect(result.exitCode == 0)
    }

    /// A character cut off by the end of the stream is still shown (as "\u{FFFD}"), so the
    /// streamed text matches the collected one.
    @Test func streamsAnUnfinishedCharacterAtTheEnd() async throws {
        let chunks = Chunks()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: [#"ok\360\237"#],  // the first 2 of the 4 bytes of 🍺
            onOutput: { chunks.add($0) }
        )
        #expect(result.standardOutput == "ok\u{FFFD}")
        #expect(chunks.joined == result.standardOutput)
    }
}

/// Thread-safe: `values` lives in a `Mutex`.
private final class Chunks: Sendable {
    private let values = Mutex<[String]>([])
    func add(_ value: String) { values.withLock { $0.append(value) } }
    var joined: String { values.withLock { $0.joined() } }
}
