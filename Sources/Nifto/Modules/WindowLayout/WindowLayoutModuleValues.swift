// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension WindowLayoutModule {
    static let descriptor = ModuleDescriptor(
        id: "window-layout",
        name: LocalizedStringResource("Windows"),
        summary: LocalizedStringResource("Snap windows to halves, thirds and quarters"),
        symbol: "rectangle.split.2x1",
        permissions: [.accessibility],
        enabledByDefault: false
    )
}

enum WindowLayoutTab: Hashable {
    case quick
    case saved
}
