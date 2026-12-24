// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import Observation

/// Records the shortcut of one action. The field shows it and gives it the key presses; the page shows `message`.
///
/// Nifto's shortcuts are paused while it listens: macOS would run the action of a registered one instead of giving
/// its keys to the field.
@Observable
final class ShortcutRecording {
    enum State: Equatable {
        case idle
        case listening
    }

    private(set) var state = State.idle
    /// The line to show near the field: what to type, or why the last press was refused. `nil` when idle.
    private(set) var message: LocalizedStringResource?
    /// The modifiers held down while listening, before the key that completes the shortcut.
    private(set) var heldModifiers: KeyModifiers = []

    @ObservationIgnored private let owner: ShortcutOwner
    @ObservationIgnored private let center: HotKeyCenter
    @ObservationIgnored private let keyNames: KeyNames
    @ObservationIgnored private let readMacOSTaken: @MainActor () -> Set<KeyCombo>
    @ObservationIgnored private let readNiftoMenuTaken: () -> Set<KeyCombo>
    @ObservationIgnored private let beep: () -> Void
    @ObservationIgnored private let onChange: (KeyCombo?) -> Void
    /// What macOS held when the recording started.
    @ObservationIgnored private var macOSTaken: Set<KeyCombo> = []
    /// What Nifto's menus held when the recording started.
    @ObservationIgnored private var niftoMenuTaken: Set<KeyCombo> = []

    /// `onChange` stores the new shortcut and gives it to the centre; `nil` when the user removed it.
    init(
        owner: ShortcutOwner, center: HotKeyCenter, keyNames: KeyNames,
        macOSTaken: @escaping @MainActor () -> Set<KeyCombo> = SystemShortcuts.current,
        niftoMenuTaken: @escaping () -> Set<KeyCombo>,
        beep: @escaping () -> Void = { NSSound.beep() },
        onChange: @escaping (KeyCombo?) -> Void
    ) {
        self.owner = owner
        self.center = center
        self.keyNames = keyNames
        readMacOSTaken = macOSTaken
        readNiftoMenuTaken = niftoMenuTaken
        self.beep = beep
        self.onChange = onChange
    }

    func start() {
        guard state == .idle else { return }
        center.pause()
        macOSTaken = readMacOSTaken()
        niftoMenuTaken = readNiftoMenuTaken()
        state = .listening
        message = "Type the shortcut for “\(owner.name)”. Escape cancels, Delete clears it."
    }

    /// The modifiers now held down. They record nothing by themselves.
    func hold(_ modifiers: KeyModifiers) {
        guard state == .listening else { return }
        heldModifiers = modifiers
    }

    @discardableResult
    func handle(_ press: KeyCombo) -> RecorderOutcome {
        let outcome = ShortcutRecorderRules.evaluate(
            press, recordingFor: owner, taken: center.combos, macOSTaken: macOSTaken, niftoMenuTaken: niftoMenuTaken)
        switch outcome {
        case .accepted(let combo): change(to: combo)
        case .clear: change(to: nil)
        case .cancel, .passFocus: endWithoutChange()
        case .refused(let refusal):
            message = line(for: refusal, press: press)
            beep()
        }
        return outcome
    }

    /// Removes the shortcut, recording or not.
    func clear() {
        // As Delete does while recording: resuming gives the freed combination to an action that waits for it.
        let hasPaused = center.pause()
        change(to: nil)
        if hasPaused { center.resume() }
    }

    /// Stops listening and keeps the shortcut: Escape, or the user went elsewhere.
    func endWithoutChange() {
        // While idle, a pause belongs to another field.
        guard state == .listening else { return }
        state = .idle
        message = nil
        heldModifiers = []
        center.resume()
    }

    /// What the field shows.
    func fieldText(for combo: KeyCombo?) -> String {
        switch state {
        case .idle: shortcutText(combo)
        case .listening where heldModifiers.isEmpty: String(localized: "Type the shortcut")
        case .listening: KeySymbols.modifiers(heldModifiers) + "…"
        }
    }

    /// What VoiceOver says for the field.
    func accessibilityLabel(for combo: KeyCombo?) -> String {
        if let message { return String(localized: message) }
        return String(localized: "Shortcut for \(owner.name): \(shortcutText(combo)), click to change it")
    }

    private func shortcutText(_ combo: KeyCombo?) -> String {
        guard let combo else { return String(localized: "None") }
        return keyNames.name(of: combo)
    }

    /// The change comes first: the centre registers the new shortcut once, when it resumes.
    private func change(to combo: KeyCombo?) {
        onChange(combo)
        endWithoutChange()
    }

    private func line(for refusal: RecorderOutcome.Refusal, press: KeyCombo) -> LocalizedStringResource {
        switch refusal {
        case .needsControlOrCommand: "Add ⌃ or ⌘ to the shortcut."
        case .takenByNifto(let other): "\(keyNames.name(of: press)) is already used by “\(other.name)”."
        case .takenByMacOS:
            """
            This shortcut is already used by macOS. You can change system shortcuts in System Settings › Keyboard › \
            Keyboard Shortcuts.
            """
        case .takenByNiftoMenu: "\(keyNames.name(of: press)) is already used in Nifto's menus."
        }
    }
}
