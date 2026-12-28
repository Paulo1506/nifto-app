// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import NiftoCore
import Observation
import os

protocol HotKeyRegistering: AnyObject {
    func register(_ combo: KeyCombo, id: UInt32) -> Bool
    func unregister(id: UInt32)
    /// Called once, before the first registration.
    func start(pressed: @escaping (UInt32) -> Void)
}

/// One centre for the whole app, so that ids never cross.
///
/// Only an active shortcut holds its combination. One that failed is kept, and tried again by `resume()`.
@Observable
final class HotKeyCenter {
    enum Registration: Equatable {
        case active
        case failed
        case none
    }

    private struct Entry {
        let id: UInt32
        let combo: KeyCombo
        let action: () -> Void
        /// False when the registration failed. While paused: the state before the pause, or the one expected after it.
        var isActive: Bool
    }

    private enum Phase {
        case running, paused, shutDown
    }

    private var entries: [ShortcutOwner: Entry] = [:]

    @ObservationIgnored private let registrar: any HotKeyRegistering
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var phase = Phase.running
    @ObservationIgnored private var lastID: UInt32 = 0

    init(registrar: any HotKeyRegistering = CarbonHotKeys()) {
        self.registrar = registrar
    }

    /// The shortcuts that failed are included.
    var combos: [ShortcutOwner: KeyCombo] {
        entries.mapValues(\.combo)
    }

    func registration(of owner: ShortcutOwner) -> Registration {
        guard let entry = entries[owner] else { return .none }
        return entry.isActive ? .active : .failed
    }

    /// The state returned is provisional while paused.
    @discardableResult
    func set(_ combo: KeyCombo?, for owner: ShortcutOwner, action: @escaping () -> Void) -> Registration {
        // Writing over the entry would keep the old key, and with it the owner's old name.
        remove(owner)
        guard let combo else { return .none }
        lastID += 1
        let isActive = activate(combo, id: lastID, for: owner)
        entries[owner] = Entry(id: lastID, combo: combo, action: action, isActive: isActive)
        return registration(of: owner)
    }

    /// With none to remove, it changes nothing, so no view redraws.
    func unregisterAll(moduleID: String) {
        for owner in entries.keys where owner.moduleID == moduleID {
            remove(owner)
        }
    }

    func shutDown() {
        pause()
        phase = .shutDown
    }

    /// Frees every key while the user records a shortcut: a registered key never reaches the recorder.
    /// Returns whether it paused them: false when they already were, and the pause is someone else's to end.
    @discardableResult
    func pause() -> Bool {
        guard phase == .running else { return false }
        phase = .paused
        for entry in entries.values where entry.isActive {
            registrar.unregister(id: entry.id)
        }
        return true
    }

    /// Registers the active shortcuts again, then tries the failed ones: their combination may be free now.
    func resume() {
        guard phase == .paused else { return }
        phase = .running
        // By id, not in the dictionary's order, which would pick at random between two waiting for one combination.
        let oldestFirst = entries.sorted { $0.value.id < $1.value.id }
        let activeFirst = oldestFirst.filter(\.value.isActive) + oldestFirst.filter { !$0.value.isActive }
        for (owner, entry) in activeFirst {
            let isActive = activate(entry.combo, id: entry.id, for: owner)
            if isActive != entry.isActive { entries[owner]?.isActive = isActive }
        }
    }

    private func activate(_ combo: KeyCombo, id: UInt32, for owner: ShortcutOwner) -> Bool {
        let held = entries.filter(\.value.isActive).mapValues(\.combo)
        guard ShortcutConflicts.owner(of: combo, recordingFor: owner, taken: held) == nil else { return false }
        guard phase == .running else { return true }
        if !hasStarted {
            hasStarted = true
            registrar.start { [weak self] id in self?.runAction(id: id) }
        }
        return registrar.register(combo, id: id)
    }

    private func remove(_ owner: ShortcutOwner) {
        guard let entry = entries[owner] else { return }
        if entry.isActive, phase == .running { registrar.unregister(id: entry.id) }
        entries[owner] = nil
    }

    /// The id may be unknown: a press can be on its way when its shortcut is removed.
    private func runAction(id: UInt32) {
        guard phase != .shutDown else { return }
        let entry = entries.values.first { $0.id == id }
        entry?.action()
    }
}

final class CarbonHotKeys: HotKeyRegistering {
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "shortcuts")
    /// "NFTO", Nifto's mark on its hot key ids.
    private static let signature: OSType = 0x4E46_544F

    private var references: [UInt32: EventHotKeyRef] = [:]
    /// False until the handler is installed: without it, a registered key would do nothing.
    private var isListening = false

    /// Never undone: the handler lives as long as the app, and macOS drops the hot keys when it quits.
    func start(pressed: @escaping (UInt32) -> Void) {
        let (ids, continuation) = AsyncStream.makeStream(of: UInt32.self)
        // Retained for good: the handler keeps this pointer.
        let sender = Unmanaged.passRetained(PressSender(continuation: continuation))
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(), sendPress, 1, &event, sender.toOpaque(), nil)
        guard status == noErr else {
            sender.release()
            Self.logger.error("Cannot listen to hot keys: \(status)")
            return
        }
        isListening = true
        Task {
            for await id in ids { pressed(id) }
        }
    }

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        guard isListening else { return false }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers.carbonFlags, EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else {
            Self.logger.error("Cannot register a hot key: \(status)")
            return false
        }
        references[id] = reference
        return true
    }

    func unregister(id: UInt32) {
        guard let reference = references.removeValue(forKey: id) else { return }
        let status = UnregisterEventHotKey(reference)
        if status != noErr { Self.logger.error("Cannot unregister a hot key: \(status)") }
    }
}

extension KeyModifiers {
    fileprivate var carbonFlags: UInt32 {
        var flags = 0
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.shift) { flags |= shiftKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }

    init(carbonFlags flags: Int) {
        self = []
        if flags & controlKey != 0 { insert(.control) }
        if flags & optionKey != 0 { insert(.option) }
        if flags & shiftKey != 0 { insert(.shift) }
        if flags & cmdKey != 0 { insert(.command) }
    }
}

/// What the C function below receives through its `userData` pointer, since it cannot capture anything.
nonisolated private final class PressSender: Sendable {
    let continuation: AsyncStream<UInt32>.Continuation

    init(continuation: AsyncStream<UInt32>.Continuation) {
        self.continuation = continuation
    }
}

nonisolated private func sendPress(
    _: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    var hotKey = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
    guard status == noErr else { return status }
    Unmanaged<PressSender>.fromOpaque(userData).takeUnretainedValue().continuation.yield(hotKey.id)
    return noErr
}
