// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import NiftoCore

@Suite("Module data path")
struct ModuleDataPathTests {
    private let storage = ModuleStorage(applicationSupport: URL(filePath: "/support"), bundleID: "com.example.app")

    @Test func pathIsBundleThenModule() {
        #expect(storage.path(for: "volume")?.path == "/support/com.example.app/volume")
    }

    @Test func dashIsKept() {
        #expect(storage.path(for: "notch-island")?.lastPathComponent == "notch-island")
    }

    @Test func emptyIdRefused() {
        #expect(storage.path(for: "") == nil)
    }

    @Test func slashRefused() {
        #expect(storage.path(for: "a/b") == nil)
    }

    @Test func dotDotRefused() {
        #expect(storage.path(for: "..") == nil)
    }

    @Test func dotRefused() {
        #expect(storage.path(for: ".") == nil)
    }
}
