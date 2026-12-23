// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// The list's filter, All, Updates or Services, each segment as wide as its text needs. SwiftUI's
/// segmented picker makes them all as wide as the longest one: in French the last one went past the
/// list's 280 pt and was cut.
struct HomebrewFilterControl: NSViewRepresentable {
    @Binding var filter: HomebrewFilter
    /// `nil`: not known, since the updates could not be read.
    let updateCount: Int?

    private func label(_ filter: HomebrewFilter) -> String {
        switch filter {
        case .all: String(localized: "All")
        case .updates:
            if let updateCount {
                String(localized: "Updates (\(updateCount))")
            } else {
                String(localized: "Updates")
            }
        // No count: with one, the three segments did not fit the 280 pt list.
        case .services: String(localized: "Services")
        }
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: HomebrewFilter.allCases.map(label), trackingMode: .selectOne, target: context.coordinator,
            action: #selector(Coordinator.choose))
        control.segmentDistribution = .fillProportionally
        control.setAccessibilityLabel(String(localized: "Show"))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.filter = $filter
        for (index, filter) in HomebrewFilter.allCases.enumerated() {
            control.setLabel(label(filter), forSegment: index)
            if filter == self.filter { control.selectedSegment = index }
        }
    }

    /// The width of the list, never more: a text too long for it ends with "…".
    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context
    ) -> CGSize? {
        let ideal = control.intrinsicContentSize
        guard let width = proposal.width, width.isFinite else { return ideal }
        return CGSize(width: width, height: ideal.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(filter: $filter) }

    final class Coordinator: NSObject {
        var filter: Binding<HomebrewFilter>

        init(filter: Binding<HomebrewFilter>) {
            self.filter = filter
        }

        @objc func choose(_ control: NSSegmentedControl) {
            filter.wrappedValue = HomebrewFilter.allCases[control.selectedSegment]
        }
    }
}
