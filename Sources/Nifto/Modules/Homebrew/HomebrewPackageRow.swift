// SPDX-License-Identifier: GPL-3.0-or-later

import NiftoCore
import SwiftUI

/// A package on two lines: its name, then its type and version; its state on the trailing side.
struct HomebrewPackageRow: View {
    let row: HomebrewRow
    /// Under the Services filter: the service's state instead of the package's, with the update
    /// arrow when there is one.
    var showsService = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(verbatim: row.package.displayName)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if row.package.isPinned {
                        Image(systemName: "pin.fill")
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            // The state on the trailing side already says "Pinned".
                            .accessibilityHidden(true)
                    }
                }
                Text("\(Text(row.package.kind.label)) · \(row.versionText)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if showsService, let service = row.service {
                    ServiceStateLabel(service: service)
                    if row.state == .updateAvailable { StateLabel(row: row, placement: .list) }
                } else {
                    StateLabel(row: row, placement: .list)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }
}

/// A package's state. Orange only for an update: it is the one that asks for action (HIG: use
/// color to convey meaning, not as decoration).
struct StateLabel: View {
    /// Where the state shows. The list is dense: a pinned package says "Pinned", and an update
    /// is its icon alone, so the version beside it has room. Its shape says it too, not only its
    /// color (HIG › Color); the title stays for VoiceOver and shows on hover. The details say
    /// "pinned" with their checkbox, and keep the words of an update, which teach the icon.
    enum Placement {
        case list
        case details
    }

    let row: HomebrewRow
    let placement: Placement

    /// On a selected row of a focused list, the row's own text color: orange may not read on
    /// the accent color (it is orange itself when the user picked orange).
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        switch row.state {
        case .installed where placement == .list && row.package.isPinned,
            .dependency where placement == .list && row.package.isPinned:
            Text("Pinned").foregroundStyle(.secondary)
        case .updateAvailable where placement == .list:
            Label("Update available", systemImage: "arrow.up.circle.fill")
                .labelStyle(.iconOnly)
                .font(.body)
                .foregroundStyle(prominence == .increased ? Color.primary : Color.orange)
                .help(Text("Update available"))
        case .updateAvailable:
            Label("Update available", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange)
        case .installed where row.package.details.updatesItself:
            // brew leaves these apps alone: they update themselves.
            Text("Updates itself").foregroundStyle(.secondary)
        case .installed:
            Text("Installed").foregroundStyle(.secondary)
        case .dependency:
            Text("Dependency").foregroundStyle(.secondary)
        case .notInstalled:
            // Secondary, as the other states: tertiary was hard to read (HIG › Color, contrast).
            Text("Not installed").foregroundStyle(.secondary)
        }
    }
}
