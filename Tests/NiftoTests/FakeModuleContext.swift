// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoCore

@testable import Nifto

extension ModuleContext {
    static func fake(
        navigation: AppNavigation = AppNavigation(),
        hotKeys: HotKeyCenter = HotKeyCenter(registrar: FakeHotKeys()),
        permissions: PermissionManager = PermissionManager(readLive: { _ in nil }),
        storage: ModuleStorage = .unavailable
    ) -> ModuleContext {
        ModuleContext(
            navigation: navigation, hotKeys: hotKeys, keyNames: .fake(), permissions: permissions, storage: storage)
    }
}

extension ModuleStorage {
    /// No folder can be created in it: a test that needs one gives its own temporary folder.
    static let unavailable = ModuleStorage(
        applicationSupport: URL(filePath: "/dev/null"), bundleID: "io.github.paulo1506.nifto.tests")
}
