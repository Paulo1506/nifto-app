// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@Suite("TemporaryDefaults")
struct TemporaryDefaultsTests {

    private var preferencesFiles: Set<String> {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.hasPrefix("nifto-tests-") })
    }

    /// Tests used to leave one `nifto-tests-<UUID>.plist` in ~/Library/Preferences per run.
    @Test func keepsValuesAndLeavesNothingBehind() throws {
        let before = preferencesFiles
        let directory: URL
        do {
            let store = try TemporaryDefaults()
            store.defaults.set(true, forKey: "written")
            #expect(store.defaults.bool(forKey: "written"))
            directory = store.directory
            #expect(FileManager.default.fileExists(atPath: directory.path))
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(preferencesFiles.subtracting(before).isEmpty)
    }
}
