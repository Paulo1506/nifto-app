// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import NiftoCore
import NiftoTestSupport
import Testing

@testable import Nifto

/// Accessibility as the test sets it: nothing is read from this Mac, and macOS is never asked.
final class FakeAccessibility: AccessibilityReading {
    var access: AccessibilityAccess
    var onPrompt: () -> Void = {}
    private(set) var readCount = 0
    let isAdHocBuild = false

    init(_ access: AccessibilityAccess = .none) { self.access = access }

    func read() -> AccessibilityAccess {
        readCount += 1
        return access
    }

    func prompt() { onPrompt() }
}

@MainActor
@Suite("Permission")
struct PermissionTests {
    /// A fresh, empty defaults domain per test, deleted after it.
    private let store: TemporaryDefaults

    init() throws { store = try TemporaryDefaults() }

    /// The default values keep the test away from this Mac: no System Settings, no notification from AppKit.
    private func makeManager(
        readLive: @escaping @MainActor (Permission) -> PermissionStatus? = { _ in nil },
        accessibility: FakeAccessibility = FakeAccessibility(),
        openURL: @escaping (URL) -> Void = { _ in },
        notifications: NotificationCenter = NotificationCenter()
    ) -> PermissionManager {
        PermissionManager(
            readLive: readLive, accessibility: accessibility, openURL: openURL, notifications: notifications,
            defaults: store.defaults)
    }

    /// What macOS answers, changed by the test.
    private final class LiveStates {
        var statuses: [Permission: PermissionStatus] = [:]
    }

    @Test func screenRecordingStateFollowsTheCheck() {
        let live = LiveStates()
        live.statuses[.screenRecording] = .notGranted
        let permissions = makeManager(readLive: { live.statuses[$0] })
        #expect(permissions.status(.screenRecording) == .notGranted)

        live.statuses[.screenRecording] = .granted
        permissions.refresh()
        #expect(permissions.status(.screenRecording) == .granted)
    }

    @Test func soundStartsNotVerified() {
        let permissions = makeManager()
        #expect(permissions.status(.audioCapture) == .unknown)
    }

    /// The lists call `refresh()` every 2 seconds: it must not erase what the module proved.
    @Test func soundFollowsTheLastReport() {
        let permissions = makeManager()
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

    @Test func fullIsGranted() {
        let permissions = makeManager(accessibility: FakeAccessibility(.full))
        #expect(permissions.accessibility == .full)
        #expect(permissions.status(.accessibility) == .granted)
    }

    @Test func partialIsGranted() {
        let permissions = makeManager(accessibility: FakeAccessibility(.partial))
        #expect(permissions.accessibility == .partial)
        #expect(permissions.status(.accessibility) == .granted)
    }

    /// Starts from full access, so that `.none` is read and not only the value before any read.
    @Test func noneIsNotGranted() {
        let accessibility = FakeAccessibility(.full)
        let permissions = makeManager(accessibility: accessibility)
        accessibility.access = .none
        permissions.refresh()
        #expect(permissions.accessibility == .none)
        #expect(permissions.status(.accessibility) == .notGranted)
    }

    @Test func accessibilityHasOneReader() {
        let permissions = makeManager(
            readLive: { $0 == .accessibility ? .notGranted : nil }, accessibility: FakeAccessibility(.full))
        #expect(permissions.status(.accessibility) == .granted)
    }

    @Test func askPromptsThenOpens() {
        var steps: [String] = []
        let accessibility = FakeAccessibility()
        let permissions = makeManager(accessibility: accessibility, openURL: { steps.append($0.absoluteString) })
        accessibility.onPrompt = {
            steps.append("prompt, already marked asked: \(permissions.wasAsked(.accessibility))")
        }
        #expect(!permissions.wasAsked(.accessibility))

        permissions.askForAccessibility()

        #expect(
            steps == [
                "prompt, already marked asked: true",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            ])
        #expect(permissions.wasAsked(.accessibility))
    }

    @Test func activationRefreshes() {
        let accessibility = FakeAccessibility(.none)
        let notifications = NotificationCenter()
        let permissions = makeManager(accessibility: accessibility, notifications: notifications)

        accessibility.access = .full
        notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)

        #expect(permissions.accessibility == .full)
    }

    /// `waitUntil` gives up after 500 short waits, long before the 18 seconds 10 reads take at the default interval.
    @Test func watchUsesInterval() async throws {
        let accessibility = FakeAccessibility()
        let permissions = makeManager(accessibility: accessibility)
        let readsBefore = accessibility.readCount
        let watching = Task { await permissions.watch(every: .milliseconds(10)) }

        #expect(try await waitUntil { accessibility.readCount - readsBefore >= 10 })

        // Returns only if the watch ends once cancelled.
        watching.cancel()
        await watching.value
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
