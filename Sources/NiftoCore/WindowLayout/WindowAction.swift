// SPDX-License-Identifier: GPL-3.0-or-later

/// The raw value is part of a settings key: it never changes.
public enum WindowAction: String, CaseIterable, Sendable {
    case left, right, top, bottom, center, fill, topLeft, topRight, bottomLeft
    case bottomRight, previousScreen, nextScreen, firstThird, centerThird, lastThird
    case leftTwoThirds, rightTwoThirds, restore

    public enum Placement: Equatable, Sendable {
        case zone(WindowZone)
        case previousScreen
        case nextScreen
        case restore
    }

    public var placement: Placement {
        switch self {
        case .left: .zone(.left)
        case .right: .zone(.right)
        case .top: .zone(.top)
        case .bottom: .zone(.bottom)
        case .center: .zone(.center)
        case .fill: .zone(.fill)
        case .topLeft: .zone(.topLeft)
        case .topRight: .zone(.topRight)
        case .bottomLeft: .zone(.bottomLeft)
        case .bottomRight: .zone(.bottomRight)
        case .previousScreen: .previousScreen
        case .nextScreen: .nextScreen
        case .firstThird: .zone(.firstThird)
        case .centerThird: .zone(.centerThird)
        case .lastThird: .zone(.lastThird)
        case .leftTwoThirds: .zone(.leftTwoThirds)
        case .rightTwoThirds: .zone(.rightTwoThirds)
        case .restore: .restore
        }
    }

    // Virtual key codes, from HIToolbox's `Events.h`.
    public var defaultCombo: KeyCombo {
        switch self {
        case .left: Self.controlOption(123)  // kVK_LeftArrow
        case .right: Self.controlOption(124)  // kVK_RightArrow
        case .top: Self.controlOption(126)  // kVK_UpArrow
        case .bottom: Self.controlOption(125)  // kVK_DownArrow
        case .center: Self.controlOption(8)  // kVK_ANSI_C
        case .fill: Self.controlOption(36)  // kVK_Return
        case .topLeft: Self.controlOption(32)  // kVK_ANSI_U
        case .topRight: Self.controlOption(34)  // kVK_ANSI_I
        case .bottomLeft: Self.controlOption(38)  // kVK_ANSI_J
        case .bottomRight: Self.controlOption(40)  // kVK_ANSI_K
        case .previousScreen: Self.controlOptionCommand(123)  // kVK_LeftArrow
        case .nextScreen: Self.controlOptionCommand(124)  // kVK_RightArrow
        case .firstThird: Self.controlOption(2)  // kVK_ANSI_D
        case .centerThird: Self.controlOption(3)  // kVK_ANSI_F
        case .lastThird: Self.controlOption(5)  // kVK_ANSI_G
        case .leftTwoThirds: Self.controlOption(14)  // kVK_ANSI_E
        case .rightTwoThirds: Self.controlOption(17)  // kVK_ANSI_T
        case .restore: Self.controlOption(51)  // kVK_Delete
        }
    }

    private static func controlOption(_ keyCode: UInt32) -> KeyCombo {
        KeyCombo(keyCode: keyCode, modifiers: [.control, .option])
    }

    private static func controlOptionCommand(_ keyCode: UInt32) -> KeyCombo {
        KeyCombo(keyCode: keyCode, modifiers: [.control, .option, .command])
    }
}
