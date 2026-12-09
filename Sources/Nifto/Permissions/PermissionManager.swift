// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics
import NiftoCore
import Observation
import SwiftUI

enum PermissionStatus: Equatable {
    case granted
    case notGranted
    /// macOS offers no public way to check it ahead of time; it is asked on first use.
    case unknown
}

/// Reads the state of each permission and sends the user to System Settings.
/// It never asks for a permission by itself: modules do, when they are turned on.
@Observable
final class PermissionManager {
    private(set) var statuses: [Permission: PermissionStatus] = [:]

    init() {
        refresh()
    }

    func status(_ permission: Permission) -> PermissionStatus {
        statuses[permission] ?? .unknown
    }

    /// Reads the current states. Call it periodically while permissions are visible,
    /// since macOS does not notify apps when the user changes them.
    func refresh() {
        let current: [Permission: PermissionStatus] = [
            .accessibility: AXIsProcessTrusted() ? .granted : .notGranted,
            .screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .notGranted,
            .audioCapture: .unknown,
        ]
        if current != statuses { statuses = current }
    }

    /// Re-reads states every 2 seconds until the calling task is cancelled
    /// (use it in a view's `.task`).
    func watch() async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func openSystemSettings(for permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}

extension Permission {
    var title: LocalizedStringResource {
        switch self {
        case .accessibility: LocalizedStringResource("Accessibility")
        case .screenRecording: LocalizedStringResource("Screen Recording")
        case .audioCapture: LocalizedStringResource("Audio Capture")
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .accessibility:
            LocalizedStringResource("Lets Nifto read and move the windows of other apps.")
        case .screenRecording:
            LocalizedStringResource("Lets Nifto capture what is on screen, only when you ask for it.")
        case .audioCapture:
            LocalizedStringResource("Lets Nifto adjust the sound of each app.")
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: "accessibility"
        case .screenRecording: "rectangle.dashed.badge.record"
        case .audioCapture: "waveform"
        }
    }

    var settingsURL: URL {
        let anchor =
            switch self {
            case .accessibility: "Privacy_Accessibility"
            case .screenRecording: "Privacy_ScreenCapture"
            case .audioCapture: "Privacy_AudioCapture"
            }
        // A constant URL: a typo would be a programmer error, caught by the unit test.
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            preconditionFailure("Invalid System Settings URL for \(self)")
        }
        return url
    }
}
