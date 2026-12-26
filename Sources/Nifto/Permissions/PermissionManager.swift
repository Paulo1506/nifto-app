// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics
import NiftoCore
import Observation

enum PermissionStatus: Equatable {
    case granted
    case notGranted
    /// Not verified yet: macOS offers no public way to read it, and no module has reported it.
    case unknown
}

/// Reads the state of each permission and sends the user to System Settings.
/// It never asks for a permission by itself: modules do, when they are turned on, and tell it with `markAsked(_:)`.
@Observable
final class PermissionManager {
    private(set) var statuses: [Permission: PermissionStatus] = [:]

    @ObservationIgnored private let readLive: @MainActor (Permission) -> PermissionStatus?
    @ObservationIgnored private let defaults: UserDefaults

    /// `readLive` reads one permission, and answers `nil` when macOS gives no way to read it.
    init(
        readLive: @escaping @MainActor (Permission) -> PermissionStatus? = PermissionManager.liveStatus,
        defaults: UserDefaults = .standard
    ) {
        self.readLive = readLive
        self.defaults = defaults
        refresh()
    }

    static func liveStatus(_ permission: Permission) -> PermissionStatus? {
        switch permission {
        case .accessibility: AXIsProcessTrusted() ? .granted : .notGranted
        case .screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        case .audioCapture: nil
        }
    }

    func status(_ permission: Permission) -> PermissionStatus {
        statuses[permission] ?? .unknown
    }

    /// Reads the current states. Call it periodically while permissions are visible,
    /// since macOS does not notify apps when the user changes them.
    /// A permission macOS gives no way to read keeps its last report.
    func refresh() {
        var current = statuses
        for permission in Permission.allCases {
            if let status = readLive(permission) { current[permission] = status }
        }
        if current != statuses { statuses = current }
    }

    /// Called by the module that can prove the state of a permission macOS gives no way to read.
    func report(_ status: PermissionStatus, for permission: Permission) {
        statuses[permission] = status
    }

    /// True once a module asked macOS for this permission; kept across launches.
    /// Not observed: a module reads it when it refreshes its own state.
    func wasAsked(_ permission: Permission) -> Bool {
        defaults.bool(forKey: Self.askedKey(permission))
    }

    /// Called by the module right before it asks macOS.
    func markAsked(_ permission: Permission) {
        defaults.set(true, forKey: Self.askedKey(permission))
    }

    private static func askedKey(_ permission: Permission) -> String {
        "permissions.\(permission.rawValue).asked"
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

/// What a permission's row shows, chosen without a view so that it is tested.
enum PermissionDisplay: Equatable {
    case granted
    case openSettings
    case askedOnFirstUse
    case notNeeded
    case notVerified
    case notGranted(opensSettings: Bool)

    init(_ permission: Permission, status: PermissionStatus, isNeeded: Bool) {
        switch (permission, status) {
        case (_, .granted):
            self = .granted
        // Only a module can prove this one: the row shows what was proved, needed or not.
        case (.audioCapture, .notGranted):
            self = .notGranted(opensSettings: isNeeded)
        case (.audioCapture, .unknown):
            self = .notVerified
        case (.accessibility, .notGranted), (.screenRecording, .notGranted):
            self = isNeeded ? .openSettings : .notNeeded
        case (.accessibility, .unknown), (.screenRecording, .unknown):
            self = isNeeded ? .askedOnFirstUse : .notNeeded
        }
    }
}

extension Permission {
    var title: LocalizedStringResource {
        switch self {
        case .accessibility: LocalizedStringResource("Accessibility")
        case .screenRecording: LocalizedStringResource("Screen Recording")
        case .audioCapture: LocalizedStringResource("System Audio Recording")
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
