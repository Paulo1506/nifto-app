// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore

enum MainMenuKeys {
    /// Hidden and disabled items count: they can come back.
    static func read(_ menu: NSMenu?) -> Set<MenuKey> {
        var keys: Set<MenuKey> = []
        for item in menu?.items ?? [] {
            keys.formUnion(read(item.submenu))
            let flags = item.keyEquivalentModifierMask
            // 🌐 is part of the shortcut: ⌃🌐F leaves ⌃F free.
            guard !item.keyEquivalent.isEmpty, !flags.contains(.function) else { continue }
            keys.insert(MenuKey(item.keyEquivalent, modifiers: KeyModifiers(flags)))
        }
        return keys
    }
}
