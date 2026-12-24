// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import NiftoCore
import Testing

@testable import Nifto

/// ⌃🌐F, as macOS adds to the Window menu. AppKit drops 🌐 from the items an app makes.
nonisolated private final class FillItem: NSMenuItem {
    override var keyEquivalent: String {
        get { "f" }
        set {}
    }
    override var keyEquivalentModifierMask: NSEvent.ModifierFlags {
        get { [.control, .function] }
        set {}
    }
}

@MainActor
@Suite("MainMenuKeys")
struct MainMenuKeysTests {
    private func item(_ key: String, _ flags: NSEvent.ModifierFlags = .command, submenu: [NSMenuItem] = [])
        -> NSMenuItem
    {
        let item = NSMenuItem(title: "Item", action: nil, keyEquivalent: key)
        item.keyEquivalentModifierMask = flags
        if !submenu.isEmpty { item.submenu = menu(submenu) }
        return item
    }

    private func menu(_ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.items = items
        return menu
    }

    @Test func mainMenuTreeIsReadWhole() {
        let bar = menu([
            item("", submenu: [item(","), .separator(), item("q")]),
            item("", submenu: [item("", submenu: [item("s", [.control, .command])]), FillItem()]),
        ])
        let expected: Set = [
            MenuKey(",", modifiers: .command), MenuKey("q", modifiers: .command),
            MenuKey("s", modifiers: [.control, .command]),
        ]
        #expect(MainMenuKeys.read(bar) == expected)
    }

    @Test func hiddenAndDisabledItemsCount() {
        let (hidden, disabled) = (item("w"), item("f"))
        hidden.isHidden = true
        disabled.isEnabled = false
        let expected: Set = [MenuKey("w", modifiers: .command), MenuKey("f", modifiers: .command)]
        #expect(MainMenuKeys.read(menu([hidden, disabled])) == expected)
    }

    @Test func noMenuHasNoKey() {
        #expect(MainMenuKeys.read(nil).isEmpty)
    }

    @Test func uppercaseKeyEquivalentMeansShift() {
        #expect(MenuKey("Z", modifiers: .command) == MenuKey("z", modifiers: [.shift, .command]))
    }

    @Test func everyKeyThatPrintsTheCharacterCounts() {
        // The Return key, and a second key that prints the same.
        let combos = MenuKeyCombos.combos(for: [MenuKey("\r", modifiers: .command)]) {
            [36: "\r", 76: "\r", 0: "a"][$0]
        }
        #expect(combos == [KeyCombo(keyCode: 36, modifiers: .command), KeyCombo(keyCode: 76, modifiers: .command)])
    }

    @Test func keyNoKeyPrintsGivesNoCombo() {
        #expect(MenuKeyCombos.combos(for: [MenuKey("?", modifiers: .command)]) { [44: "/"][$0] }.isEmpty)
    }

    /// A menu names an arrow with a character that no key prints.
    @Test(arguments: [
        (NSUpArrowFunctionKey, kVK_UpArrow), (NSDownArrowFunctionKey, kVK_DownArrow),
        (NSLeftArrowFunctionKey, kVK_LeftArrow), (NSRightArrowFunctionKey, kVK_RightArrow),
    ])
    func arrowsHaveTheirKey(character: Int, keyCode: Int) throws {
        let arrow = String(try #require(UnicodeScalar(character)))
        let combos = MenuKeyCombos.combos(for: [MenuKey(arrow, modifiers: .command)]) { _ in nil }
        #expect(combos == [KeyCombo(keyCode: UInt32(keyCode), modifiers: .command)])
    }
}
