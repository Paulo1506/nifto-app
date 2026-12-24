// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("Shortcut rules")
struct ShortcutRulesTests {
    private static let escape: UInt32 = 53
    private static let delete: UInt32 = 51
    private static let tab: UInt32 = 48
    private static let leftArrow: UInt32 = 123
    private static let letterF: UInt32 = 3
    private static let comma: UInt32 = 43
    private static let digit1: UInt32 = 18
    private static let functionKey5: UInt32 = 96

    private static let left = ShortcutOwner(moduleID: "window-layout", actionID: "left", name: "Left")
    private static let right = ShortcutOwner(moduleID: "window-layout", actionID: "right", name: "Right")
    private static let controlOptionLeft = KeyCombo(keyCode: leftArrow, modifiers: [.control, .option])

    /// Records a key press for the action "Left".
    private func evaluate(
        _ press: KeyCombo, taken: [ShortcutOwner: KeyCombo] = [:], macOSTaken: Set<KeyCombo> = [],
        niftoMenuTaken: Set<KeyCombo> = []
    ) -> RecorderOutcome {
        ShortcutRecorderRules.evaluate(
            press, recordingFor: Self.left, taken: taken, macOSTaken: macOSTaken, niftoMenuTaken: niftoMenuTaken)
    }

    // MARK: Storage

    @Test(arguments: [
        (controlOptionLeft, "123:3"),
        (KeyCombo(keyCode: delete, modifiers: [.control, .option]), "51:3"),
        (KeyCombo(keyCode: digit1, modifiers: [.control, .shift]), "18:5"),
    ])
    func storageRoundTrips(_ combo: KeyCombo, _ stored: String) {
        #expect(StoredShortcut.combo(combo).storageString == stored)
        #expect(StoredShortcut(storageString: stored) == .combo(combo))
    }

    @Test func clearedShortcutIsStoredAsNone() {
        #expect(StoredShortcut.cleared.storageString == "none")
        #expect(StoredShortcut(storageString: "none") == .cleared)
    }

    @Test(arguments: ["x", "123", "123:99", "-1:1", "123:x", "123:3:1", ""])
    func refusesBadStorage(_ stored: String) {
        #expect(StoredShortcut(storageString: stored) == .unreadable)
    }

    @Test func unreadableShortcutIsNeverStored() {
        #expect(StoredShortcut.unreadable.storageString == nil)
    }

    @Test func keyIsPrefixedByModule() {
        #expect(StoredShortcut.key(moduleID: "window-layout", actionID: "left") == "window-layout.shortcut.left")
    }

    // MARK: Recording

    @Test(arguments: [
        (KeyCombo(keyCode: escape, modifiers: []), RecorderOutcome.cancel),
        (KeyCombo(keyCode: delete, modifiers: []), .clear),
        (KeyCombo(keyCode: tab, modifiers: []), .passFocus),
        (KeyCombo(keyCode: tab, modifiers: .shift), .passFocus),
    ])
    func specialKeys(_ press: KeyCombo, _ expected: RecorderOutcome) {
        #expect(evaluate(press) == expected)
    }

    @Test(arguments: [
        KeyCombo(keyCode: leftArrow, modifiers: .option),
        KeyCombo(keyCode: letterF, modifiers: .shift),
        KeyCombo(keyCode: letterF, modifiers: [.option, .shift]),
        KeyCombo(keyCode: letterF, modifiers: []),
        KeyCombo(keyCode: functionKey5, modifiers: []),
        KeyCombo(keyCode: escape, modifiers: .shift),
        KeyCombo(keyCode: delete, modifiers: .shift),
        KeyCombo(keyCode: tab, modifiers: .option),
    ])
    func needsControlOrCommand(_ press: KeyCombo) {
        #expect(evaluate(press) == .refused(.needsControlOrCommand))
    }

    @Test(arguments: [KeyModifiers.control, .command])
    func controlOrCommandIsEnough(_ modifier: KeyModifiers) {
        let press = KeyCombo(keyCode: Self.letterF, modifiers: modifier)
        #expect(evaluate(press) == .accepted(press))
    }

    @Test func modifiedSpecialKeysAreCombos() {
        let delete = KeyCombo(keyCode: Self.delete, modifiers: [.control, .option])
        #expect(evaluate(delete) == .accepted(delete))
        let escape = KeyCombo(keyCode: Self.escape, modifiers: .control)
        #expect(evaluate(escape) == .accepted(escape))
        let tab = KeyCombo(keyCode: Self.tab, modifiers: .control)
        #expect(evaluate(tab) == .accepted(tab))
    }

    @Test(arguments: [letterF, comma])
    func niftoMenuKeysAreRefused(_ keyCode: UInt32) {
        let press = KeyCombo(keyCode: keyCode, modifiers: .command)
        #expect(evaluate(press, niftoMenuTaken: [press]) == .refused(.takenByNiftoMenu))
    }

    @Test func macOSKeysAreRefused() {
        let press = Self.controlOptionLeft
        #expect(evaluate(press, macOSTaken: [press]) == .refused(.takenByMacOS))
    }

    @Test func otherActionIsNamed() {
        let press = Self.controlOptionLeft
        #expect(evaluate(press, taken: [Self.right: press]) == .refused(.takenByNifto(Self.right)))
        // `==` leaves the name out, and the name is what the user reads.
        let holder = ShortcutConflicts.owner(of: press, recordingFor: Self.left, taken: [Self.right: press])
        #expect(holder?.name == "Right")
    }

    @Test func ownComboIsAccepted() {
        let press = Self.controlOptionLeft
        #expect(evaluate(press, taken: [Self.left: press]) == .accepted(press))
    }

    @Test func refusalOrder() {
        let press = Self.controlOptionLeft
        let taken = [Self.right: press]
        #expect(
            evaluate(press, taken: taken, macOSTaken: [press], niftoMenuTaken: [press]) == .refused(.takenByNiftoMenu))
        #expect(evaluate(press, taken: taken, macOSTaken: [press]) == .refused(.takenByMacOS))
    }

    // MARK: Owners

    @Test func ownersCompareModuleToo() {
        let captureLeft = ShortcutOwner(moduleID: "capture", actionID: "left", name: "Left")
        #expect(captureLeft != Self.left)
        let press = Self.controlOptionLeft
        #expect(evaluate(press, taken: [captureLeft: press]) == .refused(.takenByNifto(captureLeft)))
    }

    @Test func nameIsNotIdentity() {
        let renamed = ShortcutOwner(moduleID: "window-layout", actionID: "left", name: "Left Half")
        #expect(renamed == Self.left)
        // Equal owners must hash alike, or a dictionary keyed by owner can miss one.
        #expect(renamed.hashValue == Self.left.hashValue)
    }
}
