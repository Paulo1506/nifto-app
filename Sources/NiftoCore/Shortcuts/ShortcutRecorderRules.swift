// SPDX-License-Identifier: GPL-3.0-or-later

/// What a key press does while the user records a shortcut.
public enum RecorderOutcome: Equatable, Sendable {
    case accepted(KeyCombo)
    /// Stop recording and keep the current shortcut.
    case cancel
    /// Remove the current shortcut.
    case clear
    /// Move to the next field, or to the previous one with ⇧.
    case passFocus
    case refused(Refusal)

    public enum Refusal: Equatable, Sendable {
        case needsControlOrCommand
        case takenByNifto(ShortcutOwner)
        case takenByMacOS
        case takenByNiftoMenu
    }
}

/// Decides which key presses can become a shortcut.
public enum ShortcutRecorderRules {
    // Virtual key codes, from HIToolbox's `Events.h` (`kVK_Escape`, `kVK_Delete`, `kVK_Tab`).
    private static let escape: UInt32 = 53
    private static let delete: UInt32 = 51
    private static let tab: UInt32 = 48

    /// What `press` does while recording a shortcut for `owner`. When several refusals apply, Nifto's menu
    /// comes first, then macOS, then the other actions in `taken`.
    public static func evaluate(
        _ press: KeyCombo, recordingFor owner: ShortcutOwner, taken: [ShortcutOwner: KeyCombo],
        macOSTaken: Set<KeyCombo>, niftoMenuTaken: Set<KeyCombo>
    ) -> RecorderOutcome {
        switch press.keyCode {
        case escape where press.modifiers.isEmpty: return .cancel
        case delete where press.modifiers.isEmpty: return .clear
        case tab where press.modifiers.isSubset(of: .shift): return .passFocus
        default: break
        }
        // A shortcut works in every app: without ⌃ or ⌘, it would take keys used to type, such as ⇧A.
        guard !press.modifiers.isDisjoint(with: [.control, .command]) else {
            return .refused(.needsControlOrCommand)
        }
        if niftoMenuTaken.contains(press) { return .refused(.takenByNiftoMenu) }
        if macOSTaken.contains(press) { return .refused(.takenByMacOS) }
        if let other = ShortcutConflicts.owner(of: press, recordingFor: owner, taken: taken) {
            return .refused(.takenByNifto(other))
        }
        return .accepted(press)
    }
}
