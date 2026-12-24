// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport

/// A fake brew with sources. Its answers are files a test changes: "taps" (`brew tap-info`), "trust"
/// (`brew trust --json=v1`) and "config". "taps.2" is the second answer only.
final class SourcesBrew {
    let fake: FakeBrew
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "nifto-sources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fake = try FakeBrew(
            BrewScript.wgetOutdated(
                #"""
                tap-info) answer taps ;;
                config) answer config ;;
                trust) if [ "$2" = --json=v1 ]; then answer trust; else change; fi ;;
                untrust|tap|untap) change ;;
                install) while [ -e "$d/hold.install" ]; do sleep 0.05; done ;;
                """#,
                before: #"""
                    d='\#(folder.path)'
                    answer() {
                      n=1; while ! mkdir "$d/$1.started.$n" 2>/dev/null; do n=$((n + 1)); done
                      while [ -e "$d/$1.hold.$n" ]; do sleep 0.05; done
                      if [ -e "$d/$1.fails" ]; then cat "$d/$1.fails" >&2; exit 1; fi
                      if [ -e "$d/$1.$n" ]; then cat "$d/$1.$n"; else cat "$d/$1"; fi
                    }
                    change() {
                      while [ -e "$d/hold.command" ]; do sleep 0.05; done
                      if [ -e "$d/commands.fail" ]; then echo 'Error: no' >&2; exit 1; fi
                      for f in taps trust; do if [ -e "$d/$f.next" ]; then mv "$d/$f.next" "$d/$f"; fi; done
                    }
                    """#))
        try answer("taps", Self.tap("getsentry/tools"))
        try answer("trust", Self.trust(formulae: ["getsentry/tools/sentry-cli"]))
        try answer("config", "HOMEBREW_VERSION: 7.0.21")
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func answer(_ file: String, _ text: String) throws {
        try text.write(to: folder.appending(path: file), atomically: true, encoding: .utf8)
    }

    /// What brew answers once the next source or trust command has run.
    func answerAfterCommand(_ file: String, _ text: String) throws { try answer("\(file).next", text) }

    /// brew exits with 1 and this error output.
    func fail(_ file: String, _ errorOutput: String) throws { try answer("\(file).fails", errorOutput) }

    func failCommands() throws { try answer("commands.fail", "") }

    /// Keeps the source and trust commands running, until they are stopped.
    func holdCommands() throws { try answer("hold.command", "") }

    /// Keeps the nth `brew tap-info` waiting until `release`.
    func hold(_ read: Int) throws { try answer("taps.hold.\(read)", "") }

    func release(_ read: Int) throws { try remove("taps.hold.\(read)") }

    func hasStarted(_ read: Int) -> Bool { exists("taps.started.\(read)") }

    func holdInstall() throws { try answer("hold.install", "") }

    func releaseInstall() throws { try remove("hold.install") }

    private func remove(_ file: String) throws {
        try FileManager.default.removeItem(at: folder.appending(path: file))
    }

    private func exists(_ file: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: file).path)
    }

    static func tap(_ name: String, trusted: Bool = false, _ more: String = #""custom_remote": false"#) -> String {
        #"[{"name": "\#(name)", "official": false, "trusted": \#(trusted), \#(more)}]"#
    }

    static func trust(taps: [String] = [], formulae: [String] = [], casks: [String] = []) -> String {
        #"{"taps": \#(taps), "formulae": \#(formulae), "casks": \#(casks), "commands": []}"#
    }
}
