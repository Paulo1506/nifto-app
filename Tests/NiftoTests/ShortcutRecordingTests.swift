// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

@testable import Nifto

/// A recording for the action "Left", with a fake keyboard, a fake macOS and a record of what it asks.
final class RecordingFixture {
    static let moduleID = "window-layout"

    let hotKeys = FakeHotKeys()
    let center: HotKeyCenter
    let owner = ShortcutOwner(moduleID: moduleID, actionID: "left", name: "Left")
    /// What macOS holds; read again at each call.
    var macOSTaken: Set<KeyCombo> = []
    /// What Nifto's menus hold; read again at each call.
    var niftoMenuTaken: Set<KeyCombo> = []
    private(set) var macOSReads = 0
    private(set) var beeps = 0
    private(set) var changes: [KeyCombo?] = []
    /// What the module does with a new value.
    var onChange: (KeyCombo?) -> Void = { _ in }

    init() {
        center = HotKeyCenter(registrar: hotKeys)
        // A shortcut to pause, so that pausing and resuming show in the keys registered.
        center.set(Self.other, for: otherOwner) {}
    }

    nonisolated static let other = KeyCombo(keyCode: 3, modifiers: [.control, .option])
    let otherOwner = ShortcutOwner(moduleID: moduleID, actionID: "middle", name: "Center Third")

    /// Whether the shortcuts work: false while the centre is paused.
    var shortcutsWork: Bool { !hotKeys.registered.isEmpty }

    func makeRecording() -> ShortcutRecording {
        ShortcutRecording(
            owner: owner, center: center,
            keyNames: .fake(translate: { [0: "a", 3: "f", 12: "q", 20: "3"][$0] }),
            macOSTaken: { [self] in
                macOSReads += 1
                return macOSTaken
            },
            niftoMenuTaken: { [self] in niftoMenuTaken },
            beep: { [self] in beeps += 1 },
            onChange: { [self] combo in
                changes.append(combo)
                onChange(combo)
            })
    }
}

extension ShortcutRecording {
    /// The line as the user reads it.
    var messageText: String? { message.map { String(localized: $0) } }
}

@MainActor
@Suite("ShortcutRecording")
struct ShortcutRecordingTests {
    private let fixture = RecordingFixture()
    private let left = KeyCombo(keyCode: 123, modifiers: [.control, .option])
    private static let prompt = "Type the shortcut for “Left”. Escape cancels, Delete clears it."

    @Test func startPausesAndPrompts() {
        let recording = fixture.makeRecording()
        #expect(recording.state == .idle)
        #expect(recording.message == nil)
        #expect(fixture.shortcutsWork)

        recording.start()
        #expect(recording.state == .listening)
        #expect(recording.messageText == Self.prompt)
        #expect(!fixture.shortcutsWork)
    }

    /// A second click on the field: the reason of the refusal stays readable.
    @Test func startingAgainChangesNothing() {
        let recording = fixture.makeRecording()
        recording.start()
        recording.handle(KeyCombo(keyCode: 0, modifiers: .shift))
        recording.start()
        #expect(recording.messageText == "Add ⌃ or ⌘ to the shortcut.")
    }

    @Test func acceptStoresAndResumes() {
        let recording = fixture.makeRecording()
        recording.start()
        #expect(recording.handle(left) == .accepted(left))
        #expect(fixture.changes == [left])
        #expect(fixture.shortcutsWork)
        #expect(recording.state == .idle)
        #expect(recording.message == nil)
        #expect(fixture.beeps == 0)
    }

    /// The centre then registers the new shortcut once, when it resumes.
    @Test func theNewShortcutIsStoredBeforeResuming() {
        var pausedAtTheChange = false
        fixture.onChange = { [fixture] combo in
            pausedAtTheChange = !fixture.shortcutsWork
            fixture.center.set(combo, for: fixture.owner) {}
        }
        let recording = fixture.makeRecording()
        recording.start()
        recording.handle(left)
        #expect(pausedAtTheChange)
        #expect(fixture.center.registration(of: fixture.owner) == .active)
        #expect(Set(fixture.hotKeys.registered.values) == [left, RecordingFixture.other])
    }

    /// Escape, then Tab, forwards and backwards.
    @Test(arguments: [
        (KeyCombo(keyCode: 53, modifiers: []), RecorderOutcome.cancel),
        (KeyCombo(keyCode: 48, modifiers: []), .passFocus),
        (KeyCombo(keyCode: 48, modifiers: .shift), .passFocus),
    ])
    func escapeCancels(press: KeyCombo, outcome: RecorderOutcome) {
        let recording = fixture.makeRecording()
        recording.start()
        #expect(recording.handle(press) == outcome)
        #expect(fixture.changes.isEmpty)
        #expect(fixture.shortcutsWork)
        #expect(recording.state == .idle)
        #expect(recording.message == nil)
    }

    @Test func deleteClears() {
        let recording = fixture.makeRecording()
        recording.start()
        #expect(recording.handle(KeyCombo(keyCode: 51, modifiers: [])) == .clear)
        #expect(fixture.changes == [nil])
        #expect(fixture.shortcutsWork)
        #expect(recording.state == .idle)
    }

    @Test(arguments: [
        (KeyCombo(keyCode: 0, modifiers: .shift), "Add ⌃ or ⌘ to the shortcut."),
        (RecordingFixture.other, "⌃⌥F is already used by “Center Third”."),
        (
            KeyCombo(keyCode: 20, modifiers: [.shift, .command]),
            """
            This shortcut is already used by macOS. You can change system shortcuts in System Settings › Keyboard › \
            Keyboard Shortcuts.
            """
        ),
        (KeyCombo(keyCode: 12, modifiers: .command), "⌘Q is already used in Nifto's menus."),
    ])
    func refusalsBeepAndExplain(press: KeyCombo, line: String) {
        fixture.macOSTaken = [KeyCombo(keyCode: 20, modifiers: [.shift, .command])]
        fixture.niftoMenuTaken = [KeyCombo(keyCode: 12, modifiers: .command)]
        let recording = fixture.makeRecording()
        recording.start()
        recording.handle(press)
        #expect(recording.messageText == line)
        #expect(fixture.beeps == 1)
        #expect(recording.state == .listening)
        #expect(fixture.changes.isEmpty)
        #expect(!fixture.shortcutsWork)

        // The next press replaces the line.
        recording.handle(left)
        #expect(recording.message == nil)
        #expect(fixture.changes == [left])
    }

    @Test func focusLossResumes() {
        let recording = fixture.makeRecording()
        recording.start()
        recording.hold([.control])
        #expect(!fixture.shortcutsWork)
        recording.endWithoutChange()
        #expect(fixture.shortcutsWork)
        #expect(fixture.changes.isEmpty)
        #expect(recording.state == .idle)
        #expect(recording.message == nil)
        #expect(recording.heldModifiers.isEmpty)
    }

    /// Another field may be recording: this one, leaving the screen, must not wake the shortcuts up.
    @Test func endingWhileIdleDoesNotResume() {
        let recording = fixture.makeRecording()
        fixture.center.pause()
        recording.endWithoutChange()
        #expect(!fixture.shortcutsWork)
    }

    @Test func systemListReadOncePerRecording() {
        fixture.macOSTaken = [KeyCombo(keyCode: 126, modifiers: .control)]
        let recording = fixture.makeRecording()
        #expect(fixture.macOSReads == 0)
        recording.start()
        recording.handle(KeyCombo(keyCode: 0, modifiers: []))
        recording.handle(KeyCombo(keyCode: 0, modifiers: .shift))
        #expect(fixture.macOSReads == 1)
        recording.endWithoutChange()

        // A shortcut changed in System Settings meanwhile is seen.
        fixture.macOSTaken = [left]
        recording.start()
        #expect(fixture.macOSReads == 2)
        #expect(recording.handle(left) == .refused(.takenByMacOS))
    }

    /// The menus and the keyboard layout can change between two recordings.
    @Test func menuKeysAreReadAtEachStart() {
        let recording = fixture.makeRecording()
        recording.start()
        recording.endWithoutChange()

        fixture.niftoMenuTaken = [left]
        recording.start()
        #expect(recording.handle(left) == .refused(.takenByNiftoMenu))
    }

    @Test func otherOwnerIsNamed() {
        let recording = fixture.makeRecording()
        recording.start()
        #expect(recording.handle(RecordingFixture.other) == .refused(.takenByNifto(fixture.otherOwner)))
    }

    /// Recording again the shortcut the action already has is not a conflict.
    @Test func ownShortcutIsAccepted() {
        fixture.center.set(left, for: fixture.owner) {}
        let recording = fixture.makeRecording()
        recording.start()
        #expect(recording.handle(left) == .accepted(left))
    }

    @Test func fieldTextFollowsTheState() {
        let recording = fixture.makeRecording()
        #expect(recording.fieldText(for: nil) == "None")
        #expect(recording.fieldText(for: left) == "⌃⌥←")
        recording.hold([.control])
        #expect(recording.fieldText(for: left) == "⌃⌥←")

        recording.start()
        #expect(recording.fieldText(for: left) == "Type the shortcut")
        recording.hold([.option, .control])
        #expect(recording.fieldText(for: left) == "⌃⌥…")
        recording.hold([])
        #expect(recording.fieldText(for: left) == "Type the shortcut")
    }

    @Test func voiceOverLabel() {
        let recording = fixture.makeRecording()
        #expect(recording.accessibilityLabel(for: left) == "Shortcut for Left: ⌃⌥←, click to change it")
        #expect(recording.accessibilityLabel(for: nil) == "Shortcut for Left: None, click to change it")
        recording.start()
        #expect(recording.accessibilityLabel(for: left) == Self.prompt)
    }

    /// "Right" waits for the shortcut of "Left": it gets it, whether × or Delete removes it.
    @Test(arguments: [false, true])
    func clearingFreesTheShortcut(whileListening: Bool) {
        let waiting = ShortcutOwner(moduleID: "screenshot", actionID: "right", name: "Right")
        fixture.center.set(left, for: fixture.owner) {}
        fixture.center.set(left, for: waiting) {}
        #expect(fixture.center.registration(of: waiting) == .failed)
        fixture.onChange = { [fixture] combo in fixture.center.set(combo, for: fixture.owner) {} }

        let recording = fixture.makeRecording()
        if whileListening {
            recording.start()
            recording.handle(KeyCombo(keyCode: 51, modifiers: []))
        } else {
            recording.clear()
        }
        #expect(fixture.center.registration(of: waiting) == .active)
    }

    @Test(arguments: [false, true])
    func clearButtonClears(whileListening: Bool) {
        let recording = fixture.makeRecording()
        if whileListening { recording.start() }
        recording.clear()
        #expect(fixture.changes == [nil])
        #expect(recording.state == .idle)
        #expect(fixture.shortcutsWork)
    }
}
