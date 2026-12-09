// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A fresh, empty `UserDefaults` domain for one test, stored in a temporary folder.
///
/// A suite named `nifto-tests-<UUID>` would live in ~/Library/Preferences, and deleting its
/// file does not work: cfprefsd writes the (empty) domain back later, often when the test
/// process exits. An absolute path as the suite name makes macOS store the domain in that
/// file instead, so nothing reaches ~/Library/Preferences. The folder is deleted when this
/// object is released: keep it in a stored property of the test suite (one instance per test).
public final class TemporaryDefaults {
    public let defaults: UserDefaults
    /// The folder holding the domain's plist.
    public let directory: URL
    private let suiteName: String

    public init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nifto-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = directory.appendingPathComponent("defaults").path
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw CocoaError(.featureUnsupported)
        }
        self.defaults = defaults
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }
}
