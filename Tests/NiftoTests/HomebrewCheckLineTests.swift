// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Observation
import Synchronization
import Testing

@testable import Nifto

extension HomebrewCheckTests {

    typealias Connection = AutomaticCheckConditions.Connection

    /// No check is due: only the change under test can redraw the line.
    private func dateCatalogueAnHourAgo() throws { try dateCatalogue(.now - 3_600) }

    private func sentence(of module: HomebrewModule) -> String { String(localized: module.checkLine.text) }

    // MARK: What it says

    @Test(arguments: [true, false])
    func aVariableOfBrewComesFirst(_ isOn: Bool) async throws {
        let brew = try makeBrew(update: good(), others: "config) echo 'HOMEBREW_NO_AUTO_UPDATE: set' ;;")
        if isOn { turnOn() }
        let module = makeCheckedModule(brew.url, isLowPower: true)

        module.reload()
        await module.waitUntilIdle()

        #expect(
            sentence(of: module)
                == "Kept off by the HOMEBREW_NO_AUTO_UPDATE variable, for example in a brew.env file.")
        withExtendedLifetime(brew) {}
    }

    @Test func offComesBeforeWaiting() throws {
        let brew = try makeBrew(update: good())

        #expect(sentence(of: makeCheckedModule(brew.url, isLowPower: true)) == "Automatic check is off.")
        withExtendedLifetime(brew) {}
    }

    @Test(arguments: [
        (Connection(), true, "Waiting: Low Power Mode is on."),
        (Connection(isConstrained: true), false, "Waiting: Low Data Mode is on."),
        (Connection(isOffline: true), false, "Waiting for a connection."),
        (Connection(), false, "Checks automatically every day."),
    ])
    func theLineSaysWhatTheCheckWaitsFor(
        _ connection: Connection, _ isLowPower: Bool, _ expected: String
    ) async throws {
        try dateCatalogueAnHourAgo()
        let (connections, changes) = AsyncStream.makeStream(of: Connection.self)
        changes.yield(connection)
        let brew = try makeBrew(update: good())
        turnOn()
        let module = makeCheckedModule(brew.url, isLowPower: isLowPower, connections: connections)

        module.start()
        await module.waitUntilIdle()

        #expect(sentence(of: module) == expected)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func aFailedCheckChangesNothing() async throws {
        let brew = try makeBrew(update: "exit 1")
        turnOn()
        let module = makeCheckedModule(brew)

        module.start()
        try await waitForUpdate(brew)
        await module.waitUntilIdle()

        try #require(record.lastFailure != nil)
        #expect(module.checkLine == .daily)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    // MARK: What redraws it

    /// Waits for the change that observation reports, as a view does, then for the line it leads to.
    private func expectRedraw(
        of module: HomebrewModule, to line: HomebrewCheckLine, after change: () throws -> Void
    ) async throws {
        let isTold = Atomic(false)
        withObservationTracking {
            _ = module.checkLine
        } onChange: {
            isTold.store(true, ordering: .relaxed)
        }
        try change()
        #expect(try await waitUntil { isTold.load(ordering: .relaxed) })
        #expect(try await waitUntil { module.checkLine == line })
    }

    @Test func theLineFollowsTheSwitch() async throws {
        try dateCatalogueAnHourAgo()
        let brew = try makeBrew(update: good())
        let module = makeCheckedModule(brew)
        module.start()
        await module.waitUntilIdle()
        #expect(module.checkLine == .off)

        try await expectRedraw(of: module, to: .daily) { turnOn() }
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// The loop waits for brew then, and looks at the switch only once it ended.
    @Test func theLineFollowsTheSwitchWhileACheckStops() async throws {
        try Data().write(to: gate)
        let ready = cache.appending(path: "ready")
        let brew = try makeBrew(update: "trap '' INT TERM; touch '\(ready.path)'; \(waitForGate)")
        turnOn()
        let module = makeCheckedModule(brew)
        module.start()
        try #require(try await waitUntil { FileManager.default.fileExists(atPath: ready.path) })

        try await expectRedraw(of: module, to: .off) { defaults.set(false, forKey: AutomaticCheckRecord.isEnabledKey) }

        #expect(module.session.backgroundState == .stopping)
        try FileManager.default.removeItem(at: gate)
        await module.waitUntilIdle()
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theLineFollowsThePowerMode() async throws {
        try dateCatalogueAnHourAgo()
        let brew = try makeBrew(update: good())
        let notifications = NotificationCenter()
        var isLowPower = false
        turnOn()
        let module = makeCheckedModule(brew.url, isLowPower: isLowPower, notifications: notifications)
        module.start()
        await module.waitUntilIdle()

        try await expectRedraw(of: module, to: .waiting(.lowPower)) {
            isLowPower = true
            notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func theLineFollowsTheConnection() async throws {
        try dateCatalogueAnHourAgo()
        let (connections, changes) = AsyncStream.makeStream(of: Connection.self)
        let brew = try makeBrew(update: good())
        turnOn()
        let module = makeCheckedModule(brew.url, connections: connections)
        module.start()
        await module.waitUntilIdle()

        try await expectRedraw(of: module, to: .waiting(.offline)) { changes.yield(Connection(isOffline: true)) }
        module.stop()
        withExtendedLifetime(brew) {}
    }

    /// `defaults write` sends no notification to Nifto: the line follows when the loop looks again, here because the
    /// power mode, unchanged, is told once more.
    @Test func theLineFollowsASwitchChangedInTerminal() async throws {
        try dateCatalogueAnHourAgo()
        let brew = try makeBrew(update: good())
        let notifications = NotificationCenter()
        let module = makeCheckedModule(brew.url, notifications: notifications)
        module.start()
        await module.waitUntilIdle()

        try await expectRedraw(of: module, to: .daily) {
            try turnOnInTerminal()
            notifications.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
