// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ServiceManagement
import SwiftUI

enum WindowID {
    static let main = "main"
    static let settings = "settings"
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static let repositoryURL = URL(string: "https://github.com/Paulo1506/nifto-app")

    /// System Settings › General › Language & Region, where macOS sets a language per app.
    static let languageSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")
}

extension String {
    /// The localized text with its grammar agreement applied (`^[3 file](inflect: true)` →
    /// "3 files"). `String(localized:)` returns that markup as written; the attributed form
    /// applies it.
    init(inflecting resource: LocalizedStringResource) {
        self = String(AttributedString(localized: resource).characters)
    }
}

/// Nifto lives in the menu bar (no Dock icon). While one of its windows is open,
/// it becomes a regular app so the window can be found with ⌘Tab and the Dock.
///
/// It listens to AppKit's window notifications rather than counting SwiftUI
/// `onAppear`/`onDisappear`, which do not always match a window really opening or closing.
enum AppActivation {
    private static var observers: [any NSObjectProtocol] = []

    /// Call once at launch.
    static func startObserving() {
        guard observers.isEmpty else { return }
        observers = [
            observe(NSWindow.didBecomeKeyNotification) { _ in updatePolicy(closing: nil) },
            // A window shown at launch appears before the app is active: it never becomes key,
            // but its visibility (occlusion state) changes.
            observe(NSWindow.didChangeOcclusionStateNotification) { _ in updatePolicy(closing: nil) },
            observe(NSWindow.willCloseNotification) { window in updatePolicy(closing: window) },
        ]
        // Windows restored or opened at launch.
        DispatchQueue.main.async { updatePolicy(closing: nil) }
    }

    /// Calls `handler` with the notification's window each time `name` is posted.
    ///
    /// The block is synchronous on purpose: on `willClose`, the window is still open, and
    /// `updatePolicy` must run before it disappears. An async sequence would run it later.
    private static func observe(
        _ name: Notification.Name,
        handler: @escaping @MainActor @Sendable (NSWindow?) -> Void
    ) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            // `queue: .main` runs this block on the main thread, so this check cannot fail.
            MainActor.assumeIsolated { handler(window) }  // swiftlint:disable:this assume_isolated
        }
    }

    /// Opens a window and brings it to the front.
    ///
    /// macOS may refuse to activate Nifto when the user did not click in it (a module that opens
    /// its page by itself): the window is then ordered in front anyway, so it is seen, and the
    /// keyboard stays in the app being used.
    static func open(_ id: String, with openWindow: OpenWindowAction) {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: id)
        NSApp.activate()
        // SwiftUI names the window after its scene (seen on macOS 27.0.1, not documented).
        NSApp.windows.first { $0.identifier?.rawValue == id }?.orderFrontRegardless()
    }

    private static func updatePolicy(closing: NSWindow?) {
        // The menu bar panel is an NSPanel: it does not count as a window.
        let hasWindow = NSApp.windows.contains { window in
            window !== closing && window.isVisible && window.styleMask.contains(.titled) && !(window is NSPanel)
        }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }
}

/// Start Nifto at login, through the system Login Items list.
enum LaunchAtLogin {
    /// Registered, even if macOS still waits for the user's approval.
    static var isEnabled: Bool {
        [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
    }

    /// The user must allow Nifto in System Settings before it starts at login.
    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
