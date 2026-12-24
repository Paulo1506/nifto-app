// SPDX-License-Identifier: GPL-3.0-or-later

/// The modifier keys a shortcut can use. The raw value is stored in the settings: a bit never changes meaning.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = Self(rawValue: 1)
    public static let option = Self(rawValue: 2)
    public static let shift = Self(rawValue: 4)
    public static let command = Self(rawValue: 8)

    fileprivate static let all: Self = [.control, .option, .shift, .command]
}

/// A key pressed with its modifiers.
public struct KeyCombo: Hashable, Sendable {
    /// The macOS virtual key code: a position on the keyboard, not a character.
    public let keyCode: UInt32
    public let modifiers: KeyModifiers

    public init(keyCode: UInt32, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// What the settings hold for an action's shortcut. With nothing stored, the action has its default shortcut.
public enum StoredShortcut: Equatable, Sendable {
    /// The user removed the shortcut. Stored, so the default does not come back.
    case cleared
    case combo(KeyCombo)
    /// Damaged, or written by a later version. The caller uses the default and logs it.
    case unreadable

    private static let clearedString = "none"

    public init(storageString: String) {
        if storageString == Self.clearedString {
            self = .cleared
            return
        }
        let parts = storageString.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let keyCode = UInt32(parts[0]), let rawModifiers = UInt8(parts[1]) else {
            self = .unreadable
            return
        }
        let modifiers = KeyModifiers(rawValue: rawModifiers)
        // An option set accepts any bit, even one that stands for no modifier.
        guard modifiers.isSubset(of: .all) else {
            self = .unreadable
            return
        }
        self = .combo(KeyCombo(keyCode: keyCode, modifiers: modifiers))
    }

    /// `nil` for `.unreadable`, which is never written.
    public var storageString: String? {
        switch self {
        case .cleared: Self.clearedString
        case .combo(let combo): "\(combo.keyCode):\(combo.modifiers.rawValue)"
        case .unreadable: nil
        }
    }

    /// The settings key of an action's shortcut.
    public static func key(moduleID: String, actionID: String) -> String {
        "\(moduleID).shortcut.\(actionID)"
    }
}
