// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

@testable import Nifto

/// The list's filter, laid out as in the window.
@MainActor
@Suite("Homebrew filter control")
struct HomebrewFilterControlTests {

    /// Segments as wide as the longest one do not fit the list: the last one was cut.
    @Test func theThreeSegmentsFitTheList() throws {
        let control = try segmentedControl(updateCount: 12, width: 248)

        #expect(control.frame.width == 248)
        #expect(control.intrinsicContentSize.width <= 248)
    }

    /// "0" would say that everything is up to date.
    @Test(arguments: [(0, "Updates (0)"), (nil, "Updates")])
    func unreadableUpdatesHaveNoCount(_ count: Int?, _ label: String) throws {
        let control = try segmentedControl(updateCount: count, width: 248)

        #expect(control.label(forSegment: 1) == label)
    }

    @Test func choosingASegmentChangesTheFilter() throws {
        var filter = HomebrewFilter.all
        let binding = Binding(get: { filter }, set: { filter = $0 })

        for (segment, expected) in [(1, HomebrewFilter.updates), (2, .services), (0, .all)] {
            let control = try segmentedControl(filter: binding, updateCount: 12, width: 248)
            control.selectedSegment = segment
            control.sendAction(control.action, to: control.target)
            #expect(filter == expected)
            let shown = try segmentedControl(filter: binding, updateCount: 12, width: 248)
            #expect(shown.selectedSegment == segment)
        }
    }

    private func segmentedControl(
        filter: Binding<HomebrewFilter> = .constant(.all), updateCount: Int?, width: CGFloat
    ) throws -> NSSegmentedControl {
        let host = NSHostingView(
            rootView: HomebrewFilterControl(filter: filter, updateCount: updateCount).frame(width: width))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 60)
        host.layoutSubtreeIfNeeded()
        return try #require(Self.find(in: host))
    }

    private static func find(in view: NSView) -> NSSegmentedControl? {
        (view as? NSSegmentedControl) ?? view.subviews.lazy.compactMap(find).first
    }
}
