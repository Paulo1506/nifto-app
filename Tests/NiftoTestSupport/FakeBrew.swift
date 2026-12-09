// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// An executable shell script standing in for `brew` in tests.
/// The script file is deleted when this object is released: keep the object alive until the
/// end of the test (e.g. `withExtendedLifetime(brew) {}`), as only its `url` is passed on.
public final class FakeBrew: Sendable {
    public let url: URL
    /// Where each run appends its arguments, one line per run.
    private let callLog: URL

    /// - Parameter script: shell code; `$1` is the brew subcommand (`info`, `doctor`…).
    public init(_ script: String) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("fake-brew-\(UUID().uuidString)")
        url = base
        callLog = base.appendingPathExtension("calls")
        let record = "printf '%s\\n' \"$*\" >> '\(callLog.path)'"
        try "#!/bin/sh\n\(record)\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// The arguments of every run so far, joined by spaces (`"outdated --json=v2"`), in the
    /// order the runs started. Runs that overlap (e.g. `info` and `outdated` during a reload)
    /// may appear in either order.
    public var calls: [String] {
        let text = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: callLog)
    }
}
