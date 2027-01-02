// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing

/// Presses the buttons of a SwiftUI view the way VoiceOver does. They are not `NSButton`s: no view stands for them.
@MainActor
struct PressableView {
    private let host: NSView

    init(_ view: some View) {
        // SwiftUI describes its views to assistive apps only once one has said it is there.
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
        host.layoutSubtreeIfNeeded()
    }

    var buttonTitles: [String] { elements(.button).map(Self.title) }

    var checkboxTitles: [String] { elements(.checkBox).map(Self.title) }

    var texts: [String] {
        elements(.staticText).compactMap { element in
            let value: Any? = element.accessibilityValue?()
            return value as? String
        }
    }

    func isEnabled(_ title: String) throws -> Bool {
        try element(.button, title).isAccessibilityEnabled?() == true
    }

    func press(_ title: String) throws { try press(.button, title) }

    func tick(_ title: String) throws { try press(.checkBox, title) }

    func disclose(_ title: String) throws { try press(.disclosureTriangle, title) }

    private func press(_ role: NSAccessibility.Role, _ title: String) throws {
        let target = try element(role, title)
        try #require(target.isAccessibilityEnabled?() == true, "« \(title) » is dimmed")
        try #require(target.accessibilityPerformPress?() == true, "« \(title) » refused the press")
        host.layoutSubtreeIfNeeded()
    }

    private func element(_ role: NSAccessibility.Role, _ title: String) throws -> AnyObject {
        let found = elements(role).filter { Self.title($0) == title }
        try #require(found.count == 1, "\(found.count) elements named « \(title) »")
        return found[0]
    }

    private func elements(_ role: NSAccessibility.Role) -> [AnyObject] {
        Self.descendants(of: host).filter { $0.accessibilityRole?() == role }
    }

    /// `AnyObject`: SwiftUI's elements answer the methods of `NSAccessibilityProtocol` without conforming to it.
    private static func descendants(of element: AnyObject) -> [AnyObject] {
        let children = (element.accessibilityChildren?() ?? []).map { $0 as AnyObject }
        return children.flatMap { [$0] + descendants(of: $0) }
    }

    private static func title(_ element: AnyObject) -> String {
        element.accessibilityLabel?() ?? ""
    }
}
