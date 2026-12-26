// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

@MainActor
@Suite("Permission")
struct PermissionTests {
    /// A fresh, empty defaults domain per test, deleted after it.
    private let store: TemporaryDefaults

    init() throws { store = try TemporaryDefaults() }

    private func makeManager() -> PermissionManager {
        PermissionManager(readLive: { _ in nil }, defaults: store.defaults)
    }

    /// What macOS answers, changed by the test.
    private final class LiveStates {
        var statuses: [Permission: PermissionStatus] = [:]
    }

    @Test func screenRecordingStateFollowsTheCheck() {
        let live = LiveStates()
        live.statuses[.screenRecording] = .notGranted
        let permissions = PermissionManager(readLive: { live.statuses[$0] })
        #expect(permissions.status(.screenRecording) == .notGranted)

        live.statuses[.screenRecording] = .granted
        permissions.refresh()
        #expect(permissions.status(.screenRecording) == .granted)
    }

    @Test func soundStartsNotVerified() {
        let permissions = PermissionManager(readLive: { _ in nil })
        #expect(permissions.status(.audioCapture) == .unknown)
    }

    /// The lists call `refresh()` every 2 seconds: it must not erase what the module proved.
    @Test func soundFollowsTheLastReport() {
        let permissions = PermissionManager(readLive: { _ in nil })
        permissions.report(.granted, for: .audioCapture)
        #expect(permissions.status(.audioCapture) == .granted)
        permissions.refresh()
        #expect(permissions.status(.audioCapture) == .granted)

        permissions.report(.notGranted, for: .audioCapture)
        #expect(permissions.status(.audioCapture) == .notGranted)
        permissions.refresh()
        #expect(permissions.status(.audioCapture) == .notGranted)
    }

    @Test func soundCannotBeRead() {
        #expect(PermissionManager.liveStatus(.audioCapture) == nil)
    }

    @Test(arguments: [
        (PermissionStatus.unknown, false, PermissionDisplay.notVerified),
        (.unknown, true, .notVerified),
        (.granted, false, .granted),
        (.granted, true, .granted),
        (.notGranted, false, .notGranted(opensSettings: false)),
        (.notGranted, true, .notGranted(opensSettings: true)),
    ])
    func soundRowShowsWhatWasProved(_ status: PermissionStatus, isNeeded: Bool, expected: PermissionDisplay) {
        #expect(PermissionDisplay(.audioCapture, status: status, isNeeded: isNeeded) == expected)
    }

    @Test(arguments: [
        (PermissionStatus.granted, false, PermissionDisplay.granted),
        (.granted, true, .granted),
        (.notGranted, true, .openSettings),
        (.notGranted, false, .notNeeded),
        (.unknown, true, .askedOnFirstUse),
        (.unknown, false, .notNeeded),
    ])
    func otherRowsAreUnchanged(_ status: PermissionStatus, isNeeded: Bool, expected: PermissionDisplay) {
        for permission in [Permission.accessibility, .screenRecording] {
            #expect(PermissionDisplay(permission, status: status, isNeeded: isNeeded) == expected, "\(permission)")
        }
    }

    @Test(arguments: Permission.allCases)
    func neverAskedByDefault(_ permission: Permission) {
        #expect(!makeManager().wasAsked(permission))
    }

    @Test func askedIsPerPermission() {
        let permissions = makeManager()
        permissions.markAsked(.screenRecording)
        #expect(permissions.wasAsked(.screenRecording))
        #expect(!permissions.wasAsked(.accessibility))
        #expect(!permissions.wasAsked(.audioCapture))
    }

    /// A new manager on the same defaults stands for the next launch.
    @Test func askedSurvivesANewManager() {
        makeManager().markAsked(.screenRecording)
        #expect(makeManager().wasAsked(.screenRecording))
    }

    /// The key is saved on the user's Mac: changing it would forget what was asked.
    @Test func askedKeyText() {
        makeManager().markAsked(.screenRecording)
        #expect(store.defaults.bool(forKey: "permissions.screenRecording.asked"))
    }

    /// Each permission opens its own pane of Privacy & Security: the anchors are easy to mistype.
    @Test(arguments: [
        (Permission.accessibility, "Privacy_Accessibility"),
        (.screenRecording, "Privacy_ScreenCapture"),
        (.audioCapture, "Privacy_AudioCapture"),
    ])
    func settingsURLOpensItsPane(_ permission: Permission, anchor: String) {
        #expect(
            permission.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}
