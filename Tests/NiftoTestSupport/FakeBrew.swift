// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// An executable shell script standing in for `brew` in tests.
/// Its files are deleted when this object is released: keep the object alive until the
/// end of the test (e.g. `withExtendedLifetime(brew) {}`), as only its `url` is passed on.
public final class FakeBrew: Sendable {
    public let url: URL
    private let script: URL
    private let callLog: URL

    private static let launcher = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "fake-brew")

    /// - Parameter code: shell code; `$1` is the brew subcommand (`info`, `doctor`…).
    public init(_ code: String) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("fake-brew-\(UUID().uuidString)")
        url = base
        script = base.appendingPathExtension("sh")
        callLog = base.appendingPathExtension("calls")
        let record = "printf '%s\\n' \"$*\" >> '\(callLog.path)'"
        try "\(record)\n\(code)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: Self.launcher)
    }

    /// Runs that overlap (e.g. `info` and `outdated` during a reload) may appear in either order.
    public var calls: [String] {
        let text = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: script)
        try? FileManager.default.removeItem(at: callLog)
    }
}
