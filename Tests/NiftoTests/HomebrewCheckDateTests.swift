// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// brew does not say where its catalogue is, just before or just after the update of a check.
extension HomebrewCheckTests {

    private var noCacheFolder: String { "if [ \"$1\" = --cache ] && [ -f '\(failing.path)' ]; then exit 1; fi" }

    @Test func anUpdateWithNoDateAfterItIsTriedLater() async throws {
        let brew = try makeBrew(update: good() + "; touch '\(failing.path)'", before: noCacheFolder)
        let module = try await startedModule(brew)
        turnOn()

        #expect(try await waitUntil { module.checkPostponedAt != nil })
        await module.waitUntilIdle()

        #expect(record.lastFailure == nil)
        #expect(record.failureCount == 0)
        #expect(module.lastUpdate == oldDate)
        #expect(reads(brew) == [2, 2])
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }

    @Test func anUpdateWithNoDateBeforeItProvesNothing() async throws {
        let brew = try makeBrew(
            update: "rm -f '\(failing.path)'; echo 'Already up-to-date.'", before: noCacheFolder)
        let module = try await startedModule(brew)
        try Data().write(to: failing)
        turnOn()

        #expect(try await waitUntil { record.lastAttempt != nil || record.lastFailure != nil })
        try await Task.sleep(for: .milliseconds(500))
        await module.waitUntilIdle()

        #expect(record.lastFailure?.reason == .other)
        #expect(brew.calls.count { $0 == "update" } == 1)
        module.stop()
        withExtendedLifetime(brew) {}
    }
}
