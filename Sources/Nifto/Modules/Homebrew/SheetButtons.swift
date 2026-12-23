// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The buttons of a sheet, at the trailing edge: on one line, or one under the other when a translation is too long.
/// Given in the order of the line, the default one last. HIG › Alerts: "Always place the default button on the
/// trailing side of a row or at the top of a stack", so the stack reverses them.
struct SheetButtons<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Spacer()
                buttons
            }
            Group(subviews: buttons) { subviews in
                VStack(alignment: .trailing) {
                    ForEach(subviews.reversed()) { $0 }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
