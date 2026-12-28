// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import Observation
import Synchronization
import Testing

@testable import Nifto

final class FakeHotKeys: HotKeyRegistering {
    enum Call: Equatable {
        case register(KeyCombo, id: UInt32)
        case unregister(id: UInt32)
    }

    var accepts = true
    private(set) var calls: [Call] = []
    private(set) var registered: [UInt32: KeyCombo] = [:]
    private(set) var startCount = 0
    private var pressed: ((UInt32) -> Void)?

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        calls.append(.register(combo, id: id))
        if accepts { registered[id] = combo }
        return accepts
    }

    func unregister(id: UInt32) {
        calls.append(.unregister(id: id))
        registered[id] = nil
    }

    func start(pressed: @escaping (UInt32) -> Void) {
        startCount += 1
        self.pressed = pressed
    }

    func id(of combo: KeyCombo) -> UInt32? {
        registered.first { $0.value == combo }?.key
    }

    /// Delivers a press, even for an id no longer registered: a press can be on its way when its key goes.
    func press(_ id: UInt32) {
        pressed?(id)
    }
}

@MainActor
@Suite("HotKeyCenter", .serialized)
struct HotKeyCenterTests {
    private let hotKeys = FakeHotKeys()
    private let center: HotKeyCenter

    private let left = KeyCombo(keyCode: 123, modifiers: [.control, .option])
    private let right = KeyCombo(keyCode: 124, modifiers: [.control, .option])
    private let ownerA = ShortcutOwner(moduleID: "a", actionID: "one", name: "A")
    private let ownerB = ShortcutOwner(moduleID: "b", actionID: "one", name: "B")

    init() {
        center = HotKeyCenter(registrar: hotKeys)
    }

    private final class Counter {
        private(set) var calls = 0
        func add() { calls += 1 }
    }

    @Test func setRegisters() throws {
        let state = center.set(left, for: ownerA) {}
        #expect(state == .active)
        #expect(center.registration(of: ownerA) == .active)
        #expect(center.combos == [ownerA: left])
        let id = try #require(hotKeys.id(of: left))
        #expect(hotKeys.calls == [.register(left, id: id)])
    }

    /// The old key goes first: macOS never holds both for one action.
    @Test func replaceUnregistersOld() throws {
        center.set(left, for: ownerA) {}
        let old = try #require(hotKeys.id(of: left))
        center.set(right, for: ownerA) {}
        let new = try #require(hotKeys.id(of: right))
        #expect(new != old)
        #expect(hotKeys.calls == [.register(left, id: old), .unregister(id: old), .register(right, id: new)])
    }

    @Test func clearRemoves() {
        center.set(left, for: ownerA) {}
        let state = center.set(nil, for: ownerA) {}
        #expect(state == .none)
        #expect(center.registration(of: ownerA) == .none)
        #expect(center.combos.isEmpty)
        #expect(hotKeys.registered.isEmpty)
    }

    @Test func refusalIsFailed() {
        hotKeys.accepts = false
        let state = center.set(left, for: ownerA) {}
        #expect(state == .failed)
        #expect(center.registration(of: ownerA) == .failed)
        #expect(center.combos == [ownerA: left])
    }

    @Test func pressCallsItsAction() throws {
        let actionA = Counter()
        let actionB = Counter()
        center.set(left, for: ownerA) { actionA.add() }
        center.set(right, for: ownerB) { actionB.add() }

        hotKeys.press(try #require(hotKeys.id(of: right)))
        #expect(actionA.calls == 0)
        #expect(actionB.calls == 1)

        hotKeys.press(try #require(hotKeys.id(of: left)))
        #expect(actionA.calls == 1)
        #expect(actionB.calls == 1)
    }

    @Test func pressAfterClearIsIgnored() throws {
        let action = Counter()
        center.set(left, for: ownerA) { action.add() }
        let id = try #require(hotKeys.id(of: left))
        hotKeys.press(id)
        #expect(action.calls == 1)

        center.set(nil, for: ownerA) {}
        hotKeys.press(id)
        #expect(action.calls == 1)
    }

    @Test func unregisterAllIsPerModule() {
        center.set(left, for: ownerA) {}
        center.set(right, for: ownerB) {}
        center.unregisterAll(moduleID: "a")
        #expect(Array(hotKeys.registered.values) == [right])
        #expect(center.combos == [ownerB: right])
    }

    @Test func unregisterAllWithoutKeysRedrawsNothing() {
        center.set(left, for: ownerB) {}
        let changed = Mutex(false)
        withObservationTracking {
            _ = center.combos
            _ = center.registration(of: ownerB)
        } onChange: {
            changed.withLock { $0 = true }
        }
        center.unregisterAll(moduleID: "a")
        #expect(!changed.withLock { $0 })
        center.unregisterAll(moduleID: "b")
        #expect(changed.withLock { $0 })
    }

    @Test func pauseResume() throws {
        let actionA = Counter()
        let actionB = Counter()
        center.set(left, for: ownerA) { actionA.add() }
        center.set(right, for: ownerB) { actionB.add() }

        center.pause()
        #expect(hotKeys.registered.isEmpty)
        #expect(center.registration(of: ownerA) == .active)

        center.resume()
        #expect(hotKeys.registered.count == 2)
        hotKeys.press(try #require(hotKeys.id(of: left)))
        #expect(actionA.calls == 1)
        #expect(actionB.calls == 0)
        hotKeys.press(try #require(hotKeys.id(of: right)))
        #expect(actionB.calls == 1)
    }

    @Test func idsAreUnique() throws {
        center.set(left, for: ownerA) {}
        center.set(right, for: ownerB) {}
        let ids = hotKeys.calls.compactMap { call -> UInt32? in
            guard case .register(_, let id) = call else { return nil }
            return id
        }
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
    }

    @Test func heldComboFailsWithoutRegistering() {
        center.set(left, for: ownerA) {}
        let state = center.set(left, for: ownerB) {}
        #expect(state == .failed)
        #expect(center.combos == [ownerA: left, ownerB: left])
        #expect(center.registration(of: ownerA) == .active)
        #expect(hotKeys.calls.count == 1)
    }

    @Test func failedOwnerDoesNotBlock() {
        center.set(left, for: ownerA) {}
        center.set(left, for: ownerB) {}
        center.set(nil, for: ownerA) {}
        #expect(center.set(left, for: ownerA) {} == .active)
        #expect(center.registration(of: ownerB) == .failed)
        #expect(hotKeys.registered.count == 1)
    }

    /// B and the waiting owner come first by id, but A is the active one: it is registered before them.
    @Test func resumeKeepsTheActiveOwner() throws {
        let waiting = ShortcutOwner(moduleID: "b", actionID: "two", name: "Waiting")
        hotKeys.accepts = false
        center.set(left, for: ownerB) {}
        center.set(right, for: waiting) {}
        hotKeys.accepts = true
        center.set(left, for: ownerA) {}

        center.pause()
        let before = hotKeys.calls.count
        center.resume()
        #expect(center.registration(of: ownerA) == .active)
        #expect(center.registration(of: ownerB) == .failed)
        #expect(center.registration(of: waiting) == .active)
        let idA = try #require(hotKeys.id(of: left))
        let waitingID = try #require(hotKeys.id(of: right))
        #expect(
            Array(hotKeys.calls.dropFirst(before)) == [.register(left, id: idA), .register(right, id: waitingID)])
    }

    /// A recorder is open: closing it ends the pause.
    @Test func nothingComesBackAfterShutDown() throws {
        let presses = Counter()
        center.set(left, for: ownerA, action: presses.add)
        let id = try #require(hotKeys.id(of: left))
        center.pause()

        center.shutDown()
        center.resume()
        #expect(hotKeys.registered.isEmpty)
        hotKeys.press(id)
        #expect(presses.calls == 0)

        center.set(right, for: ownerB) {}
        #expect(hotKeys.registered.isEmpty)
        #expect(center.combos == [ownerA: left, ownerB: right])
    }

    @Test func setWhilePausedWaits() {
        center.set(left, for: ownerA) {}
        center.pause()
        let before = hotKeys.calls
        #expect(center.set(right, for: ownerA) {} == .active)
        #expect(hotKeys.calls == before)
        #expect(center.combos == [ownerA: right])

        center.resume()
        #expect(Array(hotKeys.registered.values) == [right])
    }

    @Test func freedComboGoesToTheWaitingOwner() {
        center.set(left, for: ownerA) {}
        center.set(left, for: ownerB) {}
        center.pause()
        center.set(nil, for: ownerA) {}
        center.resume()
        #expect(center.registration(of: ownerB) == .active)
        #expect(Array(hotKeys.registered.values) == [left])
    }

    @Test func freedComboGoesToTheOldestWaitingOwner() {
        let waiting = (0..<100).map { ShortcutOwner(moduleID: "b", actionID: "\($0)", name: "Waiting") }
        center.set(left, for: ownerA) {}
        for owner in waiting { center.set(left, for: owner) {} }
        center.pause()
        center.set(nil, for: ownerA) {}
        center.resume()
        let served = waiting.filter { center.registration(of: $0) == .active }
        #expect(served.map(\.actionID) == ["0"])
    }

    @Test func heldComboFailsWhilePausedToo() {
        center.set(left, for: ownerA) {}
        center.pause()
        #expect(center.set(left, for: ownerB) {} == .failed)

        center.resume()
        #expect(center.registration(of: ownerA) == .active)
        #expect(center.registration(of: ownerB) == .failed)
        #expect(hotKeys.registered.count == 1)
    }

    @Test func refusalAtResumeIsFailed() {
        center.set(left, for: ownerA) {}
        center.pause()
        hotKeys.accepts = false
        center.resume()
        #expect(center.registration(of: ownerA) == .failed)

        hotKeys.accepts = true
        center.pause()
        center.resume()
        #expect(center.registration(of: ownerA) == .active)
    }

    /// macOS refuses a combination this app already registered: a second `resume()` would lose the shortcut.
    @Test func extraPauseOrResumeChangesNothing() throws {
        center.set(left, for: ownerA) {}
        let id = try #require(hotKeys.id(of: left))
        center.resume()
        center.pause()
        center.pause()
        center.resume()
        center.resume()
        #expect(hotKeys.calls == [.register(left, id: id), .unregister(id: id), .register(left, id: id)])
    }

    @Test func startsAtTheFirstRegistration() {
        #expect(hotKeys.startCount == 0)
        center.set(left, for: ownerA) {}
        #expect(hotKeys.startCount == 1)
        center.set(right, for: ownerB) {}
        #expect(hotKeys.startCount == 1)
    }

    @Test func renameReachesCombos() {
        center.set(left, for: ownerA) {}
        center.set(left, for: ShortcutOwner(moduleID: "a", actionID: "one", name: "Renamed")) {}
        #expect(center.combos.keys.map(\.name) == ["Renamed"])
    }
}
