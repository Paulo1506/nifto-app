// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import Foundation
import NiftoCore
import Observation
import os

/// The part of a shortcut's name that is the same on every keyboard.
nonisolated enum KeySymbols {
    /// In the order of Apple's menus, whatever the order they were pressed in.
    private static let modifierSymbols: [(KeyModifiers, String)] = [
        (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
    ]

    /// The symbols AppKit shows in menus for these keys.
    private static let keySymbols: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_Tab: "⇥",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    static func modifiers(_ modifiers: KeyModifiers) -> String {
        modifierSymbols.filter { modifiers.contains($0.0) }.map(\.1).joined()
    }

    /// `nil` for a key that prints a character, the space bar included.
    static func fixed(keyCode: UInt32) -> String? {
        keySymbols[Int(keyCode)]
    }
}

/// Names shortcuts as the user's keyboard prints them: the same key is A on a QWERTY keyboard and Q on an AZERTY one.
///
/// A view that shows a name is drawn again when the user changes the keyboard layout.
@Observable
final class KeyNames {
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "shortcuts")

    /// Changes with the keyboard layout. Observation cannot see that macOS would now give other characters.
    private var layoutGeneration = 0

    @ObservationIgnored private let translate: @MainActor (UInt32) -> String?
    @ObservationIgnored private let translateShifted: @MainActor (UInt32) -> String?
    @ObservationIgnored private let notifications: NotificationCenter

    /// `translate` gives the character a key prints on the current layout, `translateShifted` the one it prints with ⇧.
    init(
        translate: @escaping @MainActor (UInt32) -> String? = KeyNames.liveCharacter,
        translateShifted: @escaping @MainActor (UInt32) -> String? = KeyNames.liveShiftedCharacter,
        notifications: NotificationCenter = DistributedNotificationCenter.default()
    ) {
        self.translate = translate
        self.translateShifted = translateShifted
        self.notifications = notifications
        let layoutChange = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        // Seen on macOS 27: this notification arrives at once, even while Nifto is not active.
        notifications.addObserver(self, selector: #selector(layoutChanged), name: layoutChange, object: nil)
    }

    deinit {
        notifications.removeObserver(self)
    }

    /// The modifiers, then the key: "⌃⌥A". "?" stands for a key that prints nothing and has no symbol.
    func name(of combo: KeyCombo) -> String {
        KeySymbols.modifiers(combo.modifiers) + keyName(combo.keyCode)
    }

    private func keyName(_ keyCode: UInt32) -> String {
        if let symbol = KeySymbols.fixed(keyCode: keyCode) { return symbol }
        if keyCode == UInt32(kVK_Space) { return String(localized: "Space") }
        _ = layoutGeneration  // Read so that whoever shows this name is told when the layout changes.
        // An AZERTY keyboard prints the digits with ⇧ only: show 2, as printed on the key, not É.
        if let digit = translateShifted(keyCode), digit.count == 1, Int(digit) != nil { return digit }
        // macOS gives an invisible control character for some keys, such as Help.
        guard let character = translate(keyCode), !character.isEmpty,
            !character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            Self.logger.error("No name for key \(keyCode)")
            return "?"
        }
        // As in Apple's menus: É for é, but ß stays ß, whose uppercase is "SS".
        let uppercased = character.uppercased()
        return uppercased.count == character.count ? uppercased : character
    }

    @objc private func layoutChanged() {
        layoutGeneration += 1
    }

    /// The character `keyCode` prints without modifiers, `nil` if none. Control characters are included: a menu's
    /// key equivalent can be one.
    ///
    /// On a layout without Latin letters, such as Russian, macOS answers for the last one used that has them.
    static func liveCharacter(_ keyCode: UInt32) -> String? {
        character(keyCode, modifierKeyState: 0)
    }

    /// The character `keyCode` prints with ⇧.
    static func liveShiftedCharacter(_ keyCode: UInt32) -> String? {
        // The format `UCKeyTranslate` asks for: Carbon's modifier flags, shifted right by 8 bits.
        character(keyCode, modifierKeyState: UInt32(shiftKey >> 8))
    }

    private static func character(_ keyCode: UInt32, modifierKeyState: UInt32) -> String? {
        // A code read from damaged settings can be too large.
        guard let virtualKeyCode = UInt16(exactly: keyCode) else { return nil }
        // "Copy" hands the object over to us; the "Get" below only lends it.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        // A dead key, such as the French ^, waits for the next letter: ask for its own character instead.
        let options = OptionBits(kUCKeyTranslateNoDeadKeysMask)
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = (data as Data).withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                layout, virtualKeyCode, UInt16(kUCKeyActionDisplay), modifierKeyState, UInt32(LMGetKbdType()),
                options, &deadKeyState, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
