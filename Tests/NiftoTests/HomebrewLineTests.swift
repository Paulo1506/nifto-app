// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

@testable import Nifto

@Suite("Homebrew line")
@MainActor
struct HomebrewLineTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let failure = BrewCheckFailure(reason: .offline, date: now - 60, lastLines: [])

    /// Each case has everything the ones after it need too: only the order decides.
    private func line(
        _ background: BrewSession.BackgroundState = .idle, _ command: String? = nil, isUpdating: Bool = false,
        _ updateDate: HomebrewUpdateDate = .known(now - 120), _ failure: BrewCheckFailure? = failure
    ) -> HomebrewLine {
        HomebrewLine(
            background: background, command: command, isUpdating: isUpdating, updateDate: updateDate,
            failure: failure, now: Self.now)
    }

    @Test func theFirstThatAppliesIsSaid() {
        #expect(line(.stopping, "brew doctor", isUpdating: true, .notRead) == .stoppingCheck)
        #expect(line(.checking, "brew update", isUpdating: true, .notRead) == .command("brew update"))
        #expect(line(.checking, isUpdating: true, .notRead) == .updating)
        #expect(line(.checking, nil, .notRead) == .checking)
        #expect(line(.idle, nil, .notRead) == .notRead)
        #expect(line() == .failed(Self.failure, lastSuccess: Self.now - 120))
        #expect(line(.idle, nil, .never) == .failed(Self.failure, lastSuccess: nil))
        #expect(line(.idle, nil, .known(Self.now - 120), nil) == .upToDate(Self.now - 120))
        #expect(line(.idle, nil, .never, nil) == .neverUpdated)
    }

    @Test func aFailureOlderThanTheLastSuccessIsNotSaid() {
        #expect(line(.idle, nil, .known(Self.now - 30)) == .upToDate(Self.now - 30))
    }

    /// The Mac's clock was moved back: a date in the future proves nothing.
    @Test func aSuccessInTheFutureRepairsNothing() {
        #expect(line(.idle, nil, .known(Self.now + 30)) == .failed(Self.failure, lastSuccess: Self.now + 30))
    }
}
