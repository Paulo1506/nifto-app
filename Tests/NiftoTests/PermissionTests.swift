// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore
import Testing

@testable import Nifto

@Suite("Permission")
struct PermissionTests {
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
