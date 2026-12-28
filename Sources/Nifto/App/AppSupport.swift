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

    static let languageSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")
}

extension String {
    /// `String(localized:)` returns the markup of a grammar agreement as written (`^[3 file](inflect: true)`); the
    /// attributed form applies it.
    init(inflecting resource: LocalizedStringResource) {
        self = String(AttributedString(localized: resource).characters)
    }
}

/// While one of its windows is open, Nifto becomes a regular app, so the window can be found with ⌘Tab and the Dock.
///
/// AppKit's window notifications rather than SwiftUI's `onAppear`/`onDisappear`, which do not always match a window
/// really opening or closing.
enum AppActivation {
    private static var observers: [any NSObjectProtocol] = []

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

    /// The block is synchronous on purpose: on `willClose`, the window is still open, and `updatePolicy` must run
    /// before it disappears. An async sequence would run it later.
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

    /// macOS may refuse to activate Nifto when the user did not click in it (a module that opens its page by itself):
    /// the window is then ordered in front anyway, so it is seen, and the keyboard stays in the app being used.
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

enum LaunchAtLogin {
    static var isEnabled: Bool {
        [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
    }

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
