// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import NiftoCore
import os

/// The shortcuts of macOS itself, as System Settings › Keyboard › Keyboard Shortcuts holds them.
enum SystemShortcuts {
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "shortcuts")
    /// The code macOS gives to a shortcut that has no key.
    private static let noKey = 0xFFFF

    /// The keys whose presses carry the 🌐 flag by themselves, on macOS 27.
    private static let functionKeys: Set<Int> = [
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Help, kVK_ANSI_KeypadClear,
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19,
    ]

    /// The shortcuts turned on now. Apple asks not to call it often: read it when a recording starts, not at each press.
    static func current() -> Set<KeyCombo> {
        var list: Unmanaged<CFArray>?
        let status = CopySymbolicHotKeys(&list)
        guard status == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else {
            logger.error("Cannot read the shortcuts of macOS: \(status)")
            return []
        }
        return combos(from: entries)
    }

    /// The combinations in the entries of `CopySymbolicHotKeys` that a shortcut of Nifto could also use.
    static func combos(from entries: [[String: Any]]) -> Set<KeyCombo> {
        Set(entries.compactMap(combo))
    }

    private static func combo(from entry: [String: Any]) -> KeyCombo? {
        guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
            let keyCode = entry[kHISymbolicHotKeyCode as String] as? Int, keyCode != noKey,
            let flags = entry[kHISymbolicHotKeyModifiers as String] as? Int
        else { return nil }
        // On another key, 🌐 is part of the shortcut: ⌃🌐F fills the screen, and leaves ⌃F free.
        guard flags & kEventKeyModifierFnMask == 0 || functionKeys.contains(keyCode) else { return nil }
        return KeyCombo(keyCode: UInt32(keyCode), modifiers: KeyModifiers(carbonFlags: flags))
    }
}
