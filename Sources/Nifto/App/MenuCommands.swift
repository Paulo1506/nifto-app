// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

extension FocusedValues {
    @Entry var packageSearchFocus: FocusState<Bool>.Binding?
    @Entry var showsCommandOutput: Binding<Bool>?
}

/// An item that does not apply to the window in front is dimmed, not hidden, so the menu keeps its shape (HIG › The
/// menu bar).
struct MainWindowCommands: Commands {
    @FocusedValue(\.packageSearchFocus) private var packageSearchFocus
    @FocusedValue(\.showsCommandOutput) private var showsCommandOutput

    var body: some Commands {
        // A Find for objects rather than text "might be more appropriate in the File menu"
        // (HIG, The menu bar › Edit menu), as in Finder. The ellipsis: a search is typed next.
        CommandGroup(replacing: .newItem) {
            Button("Find a Package…") { packageSearchFocus?.wrappedValue = true }
                .keyboardShortcut("f")
                .disabled(packageSearchFocus == nil)
        }
        SidebarCommands()
        // HIG (The menu bar › View menu): a title that says what the item does now ("Show
        // Output", "Hide Output"), not a checkmark.
        CommandGroup(after: .sidebar) {
            if let shows = showsCommandOutput, shows.wrappedValue {
                Button("Hide Output") { shows.wrappedValue = false }
            } else if let shows = showsCommandOutput {
                Button("Show Output") { shows.wrappedValue = true }
            } else {
                Button("Show Output") {}.disabled(true)
            }
        }
    }
}
