// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Testing

@Suite("WindowAction")
struct WindowActionTests {
    private static func controlOption(_ keyCode: UInt32, command: Bool = false) -> KeyCombo {
        KeyCombo(keyCode: keyCode, modifiers: command ? [.control, .option, .command] : [.control, .option])
    }

    private static let defaults: [(WindowAction, KeyCombo)] = [
        (.left, controlOption(123)),
        (.right, controlOption(124)),
        (.top, controlOption(126)),
        (.bottom, controlOption(125)),
        (.center, controlOption(8)),
        (.fill, controlOption(36)),
        (.topLeft, controlOption(32)),
        (.topRight, controlOption(34)),
        (.bottomLeft, controlOption(38)),
        (.bottomRight, controlOption(40)),
        (.previousScreen, controlOption(123, command: true)),
        (.nextScreen, controlOption(124, command: true)),
        (.firstThird, controlOption(2)),
        (.centerThird, controlOption(3)),
        (.lastThird, controlOption(5)),
        (.leftTwoThirds, controlOption(14)),
        (.rightTwoThirds, controlOption(17)),
        (.restore, controlOption(51)),
    ]

    @Test func eighteenActionsInOrder() {
        #expect(
            WindowAction.allCases.map(\.rawValue) == [
                "left", "right", "top", "bottom", "center", "fill", "topLeft", "topRight", "bottomLeft",
                "bottomRight", "previousScreen", "nextScreen", "firstThird", "centerThird", "lastThird",
                "leftTwoThirds", "rightTwoThirds", "restore",
            ])
    }

    @Test(arguments: defaults)
    func defaultsMatchTable(action: WindowAction, combo: KeyCombo) {
        #expect(action.defaultCombo == combo)
    }

    @Test func defaultsAreValid() {
        let owners = WindowAction.allCases.map {
            ShortcutOwner(moduleID: "window-layout", actionID: $0.rawValue, name: $0.rawValue)
        }
        let taken = Dictionary(uniqueKeysWithValues: zip(owners, WindowAction.allCases.map(\.defaultCombo)))
        for (owner, combo) in taken {
            let outcome = ShortcutRecorderRules.evaluate(
                combo, recordingFor: owner, taken: taken, macOSTaken: [], niftoMenuTaken: [])
            #expect(outcome == .accepted(combo), "\(owner.actionID)")
        }
    }

    @Test(arguments: [
        (WindowAction.left, WindowAction.Placement.zone(.left)), (.right, .zone(.right)), (.top, .zone(.top)),
        (.bottom, .zone(.bottom)), (.center, .zone(.center)), (.fill, .zone(.fill)), (.topLeft, .zone(.topLeft)),
        (.topRight, .zone(.topRight)), (.bottomLeft, .zone(.bottomLeft)), (.bottomRight, .zone(.bottomRight)),
        (.previousScreen, .previousScreen), (.nextScreen, .nextScreen), (.firstThird, .zone(.firstThird)),
        (.centerThird, .zone(.centerThird)), (.lastThird, .zone(.lastThird)),
        (.leftTwoThirds, .zone(.leftTwoThirds)), (.rightTwoThirds, .zone(.rightTwoThirds)),
    ])
    func placementsMatch(action: WindowAction, placement: WindowAction.Placement) {
        #expect(action.placement == placement)
    }

    @Test func restoreIsNoPlacement() {
        #expect(WindowAction.restore.placement == nil)
    }
}
