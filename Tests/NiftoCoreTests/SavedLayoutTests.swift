// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("Saved layouts", .serialized)
struct SavedLayoutTests {
    private static let key = "window-layout.savedLayouts"

    private let temporary: TemporaryDefaults
    private var defaults: UserDefaults { temporary.defaults }
    private var store: SavedLayoutStore { SavedLayoutStore(defaults: defaults) }

    init() throws {
        temporary = try TemporaryDefaults()
    }

    private func layout(_ name: String, shortcut: KeyCombo? = nil) -> SavedLayout {
        let window = SavedWindow(
            bundleID: "com.apple.Safari", appName: "Safari", title: "Apple",
            frame: CGRect(x: -800.5, y: 25, width: 640, height: 480), screenUUID: "37D8832A",
            screenFrame: CGRect(x: -1512, y: 25, width: 1512, height: 920), order: 0)
        return SavedLayout(name: name, windows: [window], opensClosedApps: false, shortcut: shortcut)
    }

    private func encoded(_ layout: SavedLayout) throws -> String {
        String(decoding: try JSONEncoder().encode(layout), as: UTF8.self)
    }

    // MARK: Storage

    @Test func roundTrip() throws {
        let layouts = (0..<200).map { layout("Layout \(200 - $0)") }
        try store.save(layouts)
        let loaded = store.load()
        #expect(loaded.layouts == layouts)
        #expect(loaded.unreadable == 0)
    }

    @Test func emptyDefaults() {
        let loaded = store.load()
        #expect(loaded.layouts.isEmpty)
        #expect(loaded.unreadable == 0)
    }

    @Test func keyName() throws {
        try store.save([layout("Code")])
        #expect(defaults.array(forKey: Self.key)?.count == 1)
    }

    /// Puts `item` before a valid layout, then checks that it is counted, and still there after a save.
    private func expectKept<Item: Equatable>(_ item: Item) throws {
        let code = layout("Code")
        defaults.set([item, try JSONEncoder().encode(code)] as [Any], forKey: Self.key)
        let loaded = store.load()
        #expect(loaded.layouts == [code])
        #expect(loaded.unreadable == 1)

        let mail = layout("Mail")
        try store.save([code, mail])
        #expect(store.load().layouts == [code, mail])
        let items = try #require(defaults.array(forKey: Self.key))
        #expect(items.count == 3)
        #expect(items.last as? Item == item)
    }

    @Test func corruptItemKept() throws {
        try expectKept(Data("{".utf8))
    }

    @Test func itemThatIsNotDataKept() throws {
        try expectKept("not data")
    }

    @Test func newerVersionKept() throws {
        let json = try encoded(layout("Later"))
        let newer = json.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        try #require(newer != json)
        try expectKept(Data(newer.utf8))
    }

    @Test func failedSaveChangesNothing() throws {
        let code = layout("Code")
        try store.save([code])
        let endless = SavedWindow(
            bundleID: "a", appName: "A", title: "", frame: .null, screenUUID: nil, screenFrame: .zero, order: 0)
        #expect(throws: EncodingError.self) {
            try store.save([SavedLayout(name: "Endless", windows: [endless])])
        }
        #expect(store.load().layouts == [code])
    }

    @Test func shortcutStoredAsString() throws {
        let combo = KeyCombo(keyCode: 18, modifiers: [.control, .option, .command])
        let code = layout("Code", shortcut: combo)
        #expect(try encoded(code).contains("\"shortcut\":\"18:11\""))
        try store.save([code])
        #expect(store.load().layouts == [code])
    }

    @Test(arguments: ["none", "18:99"])
    func otherStoredShortcutIsNoShortcut(_ stored: String) throws {
        let code = layout("Code", shortcut: KeyCombo(keyCode: 18, modifiers: [.control, .option, .command]))
        let json = try encoded(code).replacingOccurrences(of: "18:11", with: stored)
        try #require(json.contains(stored))
        var expected = code
        expected.shortcut = nil
        #expect(try JSONDecoder().decode(SavedLayout.self, from: Data(json.utf8)) == expected)
    }

    // MARK: Names

    @Test func nameDiffersOnlyByCaseIsUsed() {
        #expect(LayoutNames.problem("travail", existing: ["Code", "Travail"], renaming: nil) == .alreadyUsed)
    }

    @Test(arguments: [("Travaïl", "Travail"), ("Resume", "Résumé")])
    func nameDiffersByAccentIsFree(_ name: String, _ existing: String) {
        #expect(LayoutNames.problem(name, existing: [existing], renaming: nil) == nil)
    }

    @Test func renameToSelfAllowed() {
        #expect(LayoutNames.problem("Travail", existing: ["Code", "Travail"], renaming: "Travail") == nil)
    }

    @Test func caseOnlyRenameAllowed() {
        #expect(LayoutNames.problem("Travail", existing: ["Code", "travail"], renaming: "travail") == nil)
    }

    @Test func renameToAnotherLayoutIsUsed() {
        #expect(LayoutNames.problem("code", existing: ["Code", "Travail"], renaming: "Travail") == .alreadyUsed)
    }

    @Test(
        arguments: [
            (String(repeating: "a", count: 40), nil),
            (String(repeating: "a", count: 41), .tooLong),
            // One character each, several Unicode scalars.
            (String(repeating: "👩‍💻", count: 40), nil),
            (String(repeating: "👩‍💻", count: 41), .tooLong),
            ("", .empty),
            ("  ", .empty),
            ("Tra\nvail", .hasNewline),
        ] as [(String, LayoutNameProblem?)])
    func nameLimits(_ name: String, _ problem: LayoutNameProblem?) {
        #expect(LayoutNames.problem(name, existing: [], renaming: nil) == problem)
    }

    /// Compared as bytes: `==` on strings is already true for the two ways to write « é ».
    @Test func cleanNormalises() {
        #expect(Array(LayoutNames.clean(" \ne\u{301}te\u{301} ").utf8) == Array("\u{e9}t\u{e9}".utf8))
    }

    // MARK: Order

    @Test func sortsLikeFinder() {
        let numbered = ["Disposition 10", "Disposition 2"].map { layout($0) }
        #expect(numbered.sortedByName.map(\.name) == ["Disposition 2", "Disposition 10"])
        // The order of « eco » and « éco » is macOS's choice.
        let accented = ["ecz", "éco", "eco"].map { layout($0) }
        #expect(accented.sortedByName.last?.name == "ecz")
    }
}
