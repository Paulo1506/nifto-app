// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

extension WindowAction {
    var title: LocalizedStringResource {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .top: "Top"
        case .bottom: "Bottom"
        case .center: "Center"
        case .fill: "Fill"
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        case .previousScreen: "Previous Screen"
        case .nextScreen: "Next Screen"
        case .firstThird: "First Third"
        case .centerThird: "Center Third"
        case .lastThird: "Last Third"
        case .leftTwoThirds: "Left Two Thirds"
        case .rightTwoThirds: "Right Two Thirds"
        case .restore: "Restore"
        }
    }
}
