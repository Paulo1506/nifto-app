// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct WindowLayoutPage: View {
    let model: WindowLayoutModule

    var selection: Binding<WindowLayoutTab> {
        Binding(get: { model.selectedTab }, set: { model.selectedTab = $0 })
    }

    var body: some View {
        TabView(selection: selection) {
            Tab(value: WindowLayoutTab.quick) {
                Color.clear
            } label: {
                Text("Quick Layouts")
            }
            Tab(value: WindowLayoutTab.saved) {
                Color.clear
            } label: {
                Text("Saved Layouts")
            }
        }
        // The automatic style puts the tabs in the window's toolbar (seen on macOS 27.0.1).
        .tabViewStyle(.grouped)
        .padding()
        .navigationTitle(Text(model.descriptor.name))
    }
}
