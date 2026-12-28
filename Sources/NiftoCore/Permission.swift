// SPDX-License-Identifier: GPL-3.0-or-later

public enum Permission: String, CaseIterable, Sendable, Hashable, Identifiable {
    case accessibility
    case screenRecording
    case audioCapture

    public var id: String { rawValue }
}
