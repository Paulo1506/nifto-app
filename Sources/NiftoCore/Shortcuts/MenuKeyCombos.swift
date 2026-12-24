// SPDX-License-Identifier: GPL-3.0-or-later

/// The key equivalent of a menu item: a character, where a `KeyCombo` holds a position on the keyboard.
public struct MenuKey: Hashable, Sendable {
    /// Lowercase.
    public let character: String
    public let modifiers: KeyModifiers

    /// As in AppKit's menus, an uppercase letter stands for ⇧ and the letter.
    public init(_ keyEquivalent: String, modifiers: KeyModifiers) {
        character = keyEquivalent.lowercased()
        self.modifiers = character == keyEquivalent ? modifiers : modifiers.union(.shift)
    }
}

/// Finds the keys to press for a menu's key equivalents on a keyboard layout.
public enum MenuKeyCombos {
    /// The characters that stand for the arrows in a menu (`NSUpArrowFunctionKey`…), by virtual key code.
    private static let arrows: [UInt32: String] = [123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}"]

    /// Every key that prints one of `keys` without modifiers, and the arrows. `character` gives what a key prints.
    /// A character that needs ⇧, such as "?", has no combination.
    public static func combos(for keys: Set<MenuKey>, character: (UInt32) -> String?) -> Set<KeyCombo> {
        var combos: Set<KeyCombo> = []
        // The last key code in HIToolbox's `Events.h` is 126.
        for keyCode in UInt32(0)...126 {
            guard let printed = arrows[keyCode] ?? character(keyCode) else { continue }
            for key in keys where key.character == printed {
                combos.insert(KeyCombo(keyCode: keyCode, modifiers: key.modifiers))
            }
        }
        return combos
    }
}
