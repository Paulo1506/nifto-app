// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Nifto's mark: the N inside its ring of modules, one of them lit.
///
/// Drawn from `MenuBarIcon.pdf` (generated from `Resources/Icons/MenuBarIcon.svg`) as a
/// template image, so it takes the color of the menu bar or of the surrounding text.
struct NiftoMark: View {
    var size: CGFloat = 18

    /// `nil` when the app runs outside its bundle (`swift run`): a system symbol stands in.
    private static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "pdf"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "circle.dashed")
            }
        }
        .accessibilityLabel(Text(verbatim: "Nifto"))
    }
}
