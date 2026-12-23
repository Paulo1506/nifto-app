// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// The Sources line, under the Homebrew line: how many sources were added to Homebrew, and a dot when
/// one of them hides installed packages. Selecting it shows the sources in the details.
struct HomebrewSourcesRow: View {
    let model: HomebrewModule
    let isSelected: Bool
    /// Has the keyboard focus. Selected too, it is drawn as a selected row of a focused list.
    var hasFocus = false
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: "tray.2")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text("Sources")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.hasHiddenFromSources { HiddenPackagesDot() }
                if let count = model.taps.sources?.taps.count {
                    Text(count, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(FixedLineBackground(isSelected: isSelected, hasFocus: hasFocus))
        .onAppear {
            if !model.taps.wasRead { model.readSources() }
        }
    }
}

/// Orange, as the update arrow: it asks for action.
private struct HiddenPackagesDot: View {
    /// On a selected row with the keyboard, the row's own text color: the accent color under the dot
    /// may be orange too.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 8))
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
            .help(Text("Some installed packages are hidden"))
            .accessibilityLabel(Text("Some installed packages are hidden"))
    }
}

/// Draws a line fixed above the list as a row of that list: its margins, and its selection.
struct FixedLineBackground: ViewModifier {
    let isSelected: Bool
    let hasFocus: Bool
    /// A list turns its selection gray when its window is not in front: so do these lines.
    @Environment(\.appearsActive) private var appearsActive

    private var isEmphasized: Bool { isSelected && hasFocus && appearsActive }

    func body(content: Content) -> some View {
        content
            .padding(8)
            // On the accent color, text and secondary text take the colors a list gives its
            // selected row.
            .foregroundStyle(isEmphasized ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .environment(\.backgroundProminence, isEmphasized ? .increased : .standard)
            .background {
                // A selected row, with the system's accent color when it has the keyboard.
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(
                            Color(
                                nsColor: isEmphasized
                                    ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
                }
            }
    }
}
