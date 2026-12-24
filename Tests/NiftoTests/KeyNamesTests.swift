// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import Foundation
import NiftoCore
import Observation
import Synchronization
import Testing

@testable import Nifto

extension KeyNames {
    /// Names keys without reading the keyboard of this Mac, nor listening to it.
    static func fake(
        translate: @escaping @MainActor (UInt32) -> String? = { _ in nil },
        translateShifted: @escaping @MainActor (UInt32) -> String? = { _ in nil },
        notifications: NotificationCenter = NotificationCenter()
    ) -> KeyNames {
        KeyNames(translate: translate, translateShifted: translateShifted, notifications: notifications)
    }
}

/// A keyboard whose layout the test changes.
private final class FakeKeyboard {
    var character = "q"
}

@MainActor
@Suite("KeyNames")
struct KeyNamesTests {
    private static let controlOption: KeyModifiers = [.control, .option]

    private func name(ofKey keyCode: UInt32, printing character: String?, withShift shifted: String? = nil) -> String {
        KeyNames.fake(
            translate: { $0 == keyCode ? character : "wrong key" },
            translateShifted: { $0 == keyCode ? shifted : "wrong key" }
        )
        .name(of: KeyCombo(keyCode: keyCode, modifiers: Self.controlOption))
    }

    @Test(
        arguments: [
            ([.command, .shift, .option, .control], "⌃⌥⇧⌘"),
            ([.command, .control], "⌃⌘"),
            ([.shift, .option], "⌥⇧"),
            ([.control], "⌃"),
            ([.option], "⌥"),
            ([.shift], "⇧"),
            ([.command], "⌘"),
            ([], ""),
        ] as [(KeyModifiers, String)])
    func modifierOrder(_ modifiers: KeyModifiers, text: String) {
        #expect(KeySymbols.modifiers(modifiers) == text)
    }

    /// Key codes from HIToolbox's `Events.h`, written as numbers so that a wrong constant in the table shows.
    @Test(
        arguments: [
            (123, "←"), (124, "→"), (126, "↑"), (125, "↓"), (36, "↩"), (76, "⌤"), (51, "⌫"), (117, "⌦"), (53, "⎋"),
            (48, "⇥"), (115, "↖"), (119, "↘"), (116, "⇞"), (121, "⇟"),
            (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"), (98, "F7"), (100, "F8"),
            (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"), (105, "F13"), (107, "F14"), (113, "F15"),
            (106, "F16"), (64, "F17"), (79, "F18"), (80, "F19"), (90, "F20"),
        ] as [(UInt32, String)])
    func fixedSymbols(keyCode: UInt32, symbol: String) {
        #expect(KeySymbols.fixed(keyCode: keyCode) == symbol)
        #expect(name(ofKey: keyCode, printing: "\u{10}") == "⌃⌥" + symbol)
    }

    /// A, Q, 1, the space bar, the keypad's 1, Help and the keypad's Clear.
    @Test(arguments: [0, 12, 18, 49, 83, 114, 71] as [UInt32])
    func charactersAreNotFixed(keyCode: UInt32) {
        #expect(KeySymbols.fixed(keyCode: keyCode) == nil)
    }

    /// The same key prints another letter on another keyboard.
    @Test func namesUseTheLayout() {
        #expect(name(ofKey: 0, printing: "a") == "⌃⌥A")
        #expect(name(ofKey: 0, printing: "q") == "⌃⌥Q")
        #expect(name(ofKey: 18, printing: "&") == "⌃⌥&")
    }

    @Test func spaceIsAWord() {
        #expect(name(ofKey: 49, printing: " ") == "⌃⌥Space")
    }

    /// U+05 and U+1B are what macOS gives for Help and for the keypad's Clear.
    @Test(arguments: [nil, "", "\u{05}", "\u{1B}"])
    func unknownKeyIsQuestionMark(character: String?) {
        #expect(name(ofKey: 114, printing: character) == "⌃⌥?")
    }

    @Test(arguments: [("ß", "ß"), ("é", "É"), ("ç", "Ç")])
    func uppercaseStaysOneCharacter(character: String, shown: String) {
        #expect(name(ofKey: 27, printing: character) == "⌃⌥" + shown)
    }

    /// On an AZERTY keyboard, the 2 key prints é alone and 2 with ⇧.
    @Test(arguments: [
        ("é", "2", "2"), ("à", "0", "0"), ("ç", "9", "9"), ("a", "A", "A"), ("1", "!", "1"), ("&", "%", "&"),
        ("a", "12", "A"),
    ])
    func digitKeysShowTheirDigit(character: String, shifted: String, shown: String) {
        #expect(name(ofKey: 19, printing: character, withShift: shifted) == "⌃⌥" + shown)
    }

    /// Damaged settings can hold any number. No key has this code, so the keyboard is not read.
    @Test func impossibleKeyCodePrintsNothing() {
        #expect(KeyNames.liveCharacter(UInt32.max) == nil)
        #expect(KeyNames.liveShiftedCharacter(UInt32.max) == nil)
    }

    /// Whoever shows a name is told to draw it again, without knowing about keyboard layouts.
    @Test func layoutChangeRedrawsNames() {
        let notifications = NotificationCenter()
        let keyboard = FakeKeyboard()
        let keyNames = KeyNames.fake(translate: { _ in keyboard.character }, notifications: notifications)
        let combo = KeyCombo(keyCode: 12, modifiers: Self.controlOption)

        for (character, shown) in [("a", "⌃⌥A"), ("q", "⌃⌥Q")] {
            let redrawn = Mutex(false)
            withObservationTracking {
                _ = keyNames.name(of: combo)
            } onChange: {
                redrawn.withLock { $0 = true }
            }
            keyboard.character = character
            #expect(!redrawn.withLock { $0 })
            notifications.post(
                name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
            #expect(redrawn.withLock { $0 })
            #expect(keyNames.name(of: combo) == shown)
        }
    }
}
