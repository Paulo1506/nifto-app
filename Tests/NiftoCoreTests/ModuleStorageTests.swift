// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("ModuleStorage")
struct ModuleStorageTests {
    private let temporary: TemporaryDefaults
    private let storage: ModuleStorage
    private let bundleFolder: URL

    init() throws {
        temporary = try TemporaryDefaults()
        storage = ModuleStorage(applicationSupport: temporary.directory, bundleID: "com.example.app")
        bundleFolder = temporary.directory.appending(path: "com.example.app")
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    @Test func createsFolder() throws {
        let folder = try storage.directory(for: "a")
        #expect(folder.path == bundleFolder.appending(path: "a").path)
        #expect(isFolder(folder))
    }

    @Test func folderIsPrivate() throws {
        #expect(try mode(storage.directory(for: "a")) == 0o700)
    }

    @Test func secondCallReuses() throws {
        let first = try storage.directory(for: "a")
        #expect(try storage.directory(for: "a") == first)
    }

    @Test func existingFolderUntouched() throws {
        let existing = bundleFolder.appending(path: "a")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: existing.path)
        let file = existing.appending(path: "kept")
        try Data("text".utf8).write(to: file)

        #expect(try storage.directory(for: "a").path == existing.path)
        #expect(try mode(existing) == 0o755)
        #expect(try Data(contentsOf: file) == Data("text".utf8))
    }

    @Test func deletedFolderIsCreatedAgain() throws {
        let folder = try storage.directory(for: "a")
        try FileManager.default.removeItem(at: bundleFolder)

        #expect(try storage.directory(for: "a") == folder)
        #expect(try mode(folder) == 0o700)
    }

    @Test func readOnlyRootThrows() throws {
        let root = temporary.directory.path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root) }

        #expect { try storage.directory(for: "a") } throws: { ($0 as? CocoaError)?.code == .fileWriteNoPermission }
    }

    @Test func badIdThrows() {
        #expect { try storage.directory(for: "..") } throws: {
            ($0 as? CocoaError)?.code == .fileWriteInvalidFileName
        }
        #expect(!FileManager.default.fileExists(atPath: bundleFolder.path))
    }

    @Test func fileInThePlaceIsKept() throws {
        let file = bundleFolder.appending(path: "a")
        try FileManager.default.createDirectory(at: bundleFolder, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: file)

        #expect { try storage.directory(for: "a") } throws: { ($0 as? CocoaError)?.code == .fileWriteFileExists }
        #expect(try Data(contentsOf: file) == Data("text".utf8))
    }
}
