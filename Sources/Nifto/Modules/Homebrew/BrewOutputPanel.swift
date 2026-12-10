// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import SwiftUI

/// The output of the brew commands the user started. Shared by every Homebrew section: they
/// all run their commands through the same session. The command running now, with Stop, is
/// shown on the Homebrew line above the package list, the one place for it whether this panel
/// is shown or hidden.
struct BrewOutputPanel: View {
    let session: BrewSession

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Output")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.output.text, forType: .string)
                }
                .controlSize(.small)
                .disabled(session.output.isEmpty)
                Button("Clear", action: session.clearOutput)
                    .controlSize(.small)
                    .disabled(session.output.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            ScrollViewReader { proxy in
                ScrollView {
                    // Lazy: only the visible lines are laid out, however long the log gets.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(session.output.displayLines) { line in
                            Text(verbatim: line.text.isEmpty ? " " : line.text)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .id(line.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                .onChange(of: session.output.lastID) { _, lastID in
                    if let lastID { proxy.scrollTo(lastID, anchor: .bottom) }
                }
            }
        }
        .background(.background.secondary)
    }
}
