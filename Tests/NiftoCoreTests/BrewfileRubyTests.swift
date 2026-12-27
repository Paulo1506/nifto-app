// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

/// The Ruby that `brew config` names. Without Homebrew, the tests that need it fail.
enum HomebrewRuby {
    /// Asked once: `brew config` takes about 0.4 s.
    static let url = Task {
        let brew = try #require(BrewClient.locate())
        return try #require(BrewParser.homebrewRuby(fromConfig: try await brew.run(["config"]).standardOutput))
    }
}

@Suite("Reading a Brewfile with Homebrew's Ruby", .timeLimit(.minutes(2)))
struct BrewfileRubyTests {

    private func read(_ text: String) async throws -> BrewfileDocument {
        try await BrewfileReader(ruby: HomebrewRuby.url.value).read(Data(text.utf8), host: .current)
    }

    /// Each of these would create a file if it ran.
    @Test func theFileIsNeverRun() async throws {
        let trace = FileManager.default.temporaryDirectory.appending(path: "nifto-trace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: trace) }
        let path = trace.path
        let document = try await read(
            "BEGIN { File.write(\"\(path)\", \"\") }\nFile.write(\"\(path)\", \"\")\n`touch \(path)`\nbrew \"a\"")
        #expect(document.entries.map(\.name) == ["a"])
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    /// Runs this text, written here, with methods that only note the lines of `tap`, `brew` and `cask`.
    @Test func rubyRunsEveryImportedLine() async throws {
        let text = """
            tap "u/r"
            brew "a"
            [1].each do |x|
              brew "no"
            end
            brew "b" if OS.mac?
            brew "no" if OS.linux?
            if OS.linux?
              cask "no"
            end
            note = <<~EOS
              brew "no"
            EOS
            brew "c",
              link: true
            words = %w[
              brew
            ]
            cask "d", args: { appdir: "~/A" }
            """
        let run = """
            LINES = []
            module OS; def self.mac? = true; def self.linux? = false; end
            def note(name) = LINES << "#{caller_locations(2, 1).first.lineno} #{name}"
            def tap(name, *, **) = note(name)
            def brew(name, *, **) = note(name)
            def cask(name, *, **) = note(name)
            eval(ARGV[0], binding, "text", 1)
            puts LINES
            """
        let result = try await CommandRunner.run(
            executable: HomebrewRuby.url.value, arguments: ["--disable=gems", "-e", run, text], environment: [:])
        let noted = Set(result.standardOutput.split(separator: "\n").map(String.init))
        let imported = try await read(text).entries
        #expect(imported.map(\.name) == ["u/r", "a", "b", "c", "d"])
        #expect(imported.allSatisfy { noted.contains("\($0.line) \($0.name)") }, "\(noted) \(result.standardError)")
    }

    // MARK: Finding and running it

    @Test func rubyComesFromBrewConfig() async throws {
        let ruby = try await HomebrewRuby.url.value
        let brew = try FakeBrew("echo 'Homebrew Ruby: 4.0.10 => \(ruby.path)'")
        let document = try await BrewClient(executable: brew.url).readBrewfile(Data("brew \"a\"".utf8))
        #expect(document.entries.map(\.name) == ["a"])
        #expect(brew.calls == ["config"])
        withExtendedLifetime(brew) {}
    }

    @Test func aFileRefusedFromItsBytesStartsNothing() async throws {
        let brew = try FakeBrew("exit 1")
        await #expect(throws: BrewfileRefusal.notUTF8) {
            try await BrewClient(executable: brew.url).readBrewfile(Data([0xFF]))
        }
        #expect(brew.calls.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: ["HOMEBREW_PREFIX: /opt/homebrew", "Homebrew Ruby: 4.0.10 => /nowhere/ruby"])
    func withoutHomebrewsRubyNothingIsRead(_ config: String) async throws {
        let brew = try FakeBrew("echo '\(config)'")
        await #expect(throws: BrewfileReadError.noHomebrewRuby) {
            try await BrewClient(executable: brew.url).readBrewfile(Data("brew \"a\"".utf8))
        }
        withExtendedLifetime(brew) {}
    }

    /// The first one fails after a good answer, the second one answers something else.
    @Test(arguments: [#"echo '{"statements":{"list":[]}}'; exit 1"#, "echo hello"])
    func anAnswerNiftoCannotUseIsRefused(_ script: String) async throws {
        let ruby = try FakeBrew(script)
        await #expect(throws: BrewfileReadError.noHomebrewRuby) {
            try await BrewfileReader(ruby: ruby.url).read(Data("brew \"a\"".utf8), host: .current)
        }
        withExtendedLifetime(ruby) {}
    }

    /// The fake Ruby notes what it is given: the last argument is the copy of the file.
    @Test(arguments: [0, 1])
    func theCopyIsPrivateAndRemoved(_ exitCode: Int) async throws {
        let notes = FileManager.default.temporaryDirectory.appending(path: "nifto-notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: notes) }
        let ruby = try FakeBrew(
            """
            for copy; do :; done
            { echo "$copy"; stat -f %Lp "$copy" "$(dirname "$copy")"; cat "$copy"; env | grep -c '^HOME='; } \\
              > '\(notes.path)'
            echo '{"statements":{"list":[]}}'
            exit \(exitCode)
            """)
        _ = try? await BrewfileReader(ruby: ruby.url).read(Data("brew \"a\"\n".utf8), host: .current)
        let lines = try String(contentsOf: notes, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(Array(lines.dropFirst()) == ["600", "700", "brew \"a\"", "0"])
        #expect(!FileManager.default.fileExists(atPath: URL(filePath: lines[0]).deletingLastPathComponent().path))
        withExtendedLifetime(ruby) {}
    }
}
