// SPDX-License-Identifier: GPL-3.0-or-later

/// The action a shortcut belongs to.
public struct ShortcutOwner: Hashable, Sendable {
    public let moduleID: String
    public let actionID: String
    /// Shown to the user. Not part of equality: a renamed action is still the same owner.
    public let name: String

    public init(moduleID: String, actionID: String, name: String) {
        self.moduleID = moduleID
        self.actionID = actionID
        self.name = name
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.moduleID == rhs.moduleID && lhs.actionID == rhs.actionID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(moduleID)
        hasher.combine(actionID)
    }
}

/// Finds the shortcuts two actions would share.
public enum ShortcutConflicts {

    /// The other action holding `combo`, or `nil`. The shortcut `owner` already has is never a conflict.
    public static func owner(
        of combo: KeyCombo, recordingFor owner: ShortcutOwner, taken: [ShortcutOwner: KeyCombo]
    ) -> ShortcutOwner? {
        taken.first { $0.value == combo && $0.key != owner }?.key
    }
}
