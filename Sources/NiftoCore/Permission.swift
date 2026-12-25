// SPDX-License-Identifier: GPL-3.0-or-later

/// macOS privacy permissions a module can require.
/// A permission is only requested when a module that needs it is turned on.
public enum Permission: String, CaseIterable, Sendable, Hashable, Identifiable {
    /// Read and move other apps' windows (window layout, Dock).
    case accessibility
    /// Capture screen content (screenshots, window previews).
    case screenRecording
    /// Capture system sounds, the audio of other apps (Sound module).
    case audioCapture

    public var id: String { rawValue }
}
