// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import NiftoCore
import Testing

@testable import Nifto

@MainActor
@Suite("SystemShortcuts")
struct SystemShortcutsTests {
    /// An entry as `CopySymbolicHotKeys` gives it.
    private func entry(_ keyCode: Int, _ flags: Int, enabled: Bool = true) -> [String: Any] {
        [
            kHISymbolicHotKeyCode as String: keyCode, kHISymbolicHotKeyModifiers as String: flags,
            kHISymbolicHotKeyEnabled as String: enabled,
        ]
    }

    /// The flags are written as macOS 27 gives them: ⌘ 0x100, ⇧ 0x200, ⌥ 0x800, ⌃ 0x1000, 🌐 0x20000.
    @Test func readsMacOSEntries() {
        let combos = SystemShortcuts.combos(from: [
            entry(20, 0x300),  // ⇧⌘3, a screenshot
            entry(49, 0x1800),  // ⌃⌥Space
            entry(46, 0x100, enabled: false),  // ⌘M, turned off
            entry(65535, 0x100),  // no key
            entry(126, 0x21000),  // ⌃↑: an arrow always carries 🌐
            entry(3, 0x21000),  // ⌃🌐F, which leaves ⌃F free
            [:],
        ])
        #expect(
            combos == [
                KeyCombo(keyCode: 20, modifiers: [.shift, .command]),
                KeyCombo(keyCode: 49, modifiers: [.control, .option]),
                KeyCombo(keyCode: 126, modifiers: .control),
            ])
    }

    /// Arrows, F1 to F19, Home, End, Page Up, Page Down, Forward Delete, Help and the keypad's Clear.
    @Test(arguments: [
        123, 124, 125, 126, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 71,
        115, 119, 116, 121, 117, 114,
    ])
    func functionKeysAlwaysCarryTheGlobeFlag(keyCode: Int) {
        let combos = SystemShortcuts.combos(from: [entry(keyCode, 0x21000)])
        #expect(combos == [KeyCombo(keyCode: UInt32(keyCode), modifiers: .control)])
    }
}
