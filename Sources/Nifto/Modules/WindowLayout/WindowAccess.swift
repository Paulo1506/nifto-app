// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
@preconcurrency import ApplicationServices
import NiftoCore

enum WindowHandle {
    case other(pid: pid_t, element: AXUIElement)
    case nifto(NSWindow)
}

enum WindowKind {
    case standard, sheet, fullScreen, minimized, notWindow
}

enum WindowAccessError: Error {
    case noPermission, appNotAnswering, failed
}

/// Frames have their origin at the top-left corner of the main screen, y growing down.
protocol WindowAccessing {
    func frontWindow() throws(WindowAccessError) -> WindowHandle?
    func kind(of window: WindowHandle) throws(WindowAccessError) -> WindowKind
    func isOnShownSpace(_ window: WindowHandle) throws(WindowAccessError) -> Bool
    func canResize(_ window: WindowHandle) throws(WindowAccessError) -> Bool
    func number(of window: WindowHandle) -> CGWindowID
    func frame(of window: WindowHandle) throws(WindowAccessError) -> CGRect
    func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError)
    func setPosition(_ position: CGPoint, of window: WindowHandle) throws(WindowAccessError)
    func isEnhancedUIOn(for window: WindowHandle) throws(WindowAccessError) -> Bool
    func setEnhancedUI(_ isOn: Bool, for window: WindowHandle) throws(WindowAccessError)
}

struct LiveWindowAccess: WindowAccessing {
    private static let enhancedUI = "AXEnhancedUserInterface"
    private let identity = WindowIdentity()

    init() {
        // Set on the system-wide element, it applies to every app: each call to one that hangs gives up after a second.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
    }

    func frontWindow() throws(WindowAccessError) -> WindowHandle? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier else {
            return NSApplication.shared.keyWindow.map { .nifto($0) }
        }
        let element = AXUIElementCreateApplication(pid)
        let focused = try element.element(kAXFocusedWindowAttribute)
        let window = if let focused { focused } else { try element.element(kAXMainWindowAttribute) }
        return window.map { .other(pid: pid, element: $0) }
    }

    func kind(of window: WindowHandle) throws(WindowAccessError) -> WindowKind {
        switch window {
        case .nifto(let window):
            if window.isSheet { return .sheet }
            if window is NSPanel || !window.styleMask.contains(.titled) { return .notWindow }
            if window.styleMask.contains(.fullScreen) { return .fullScreen }
            return window.isMiniaturized ? .minimized : .standard
        case .other(_, let element):
            let role = try element.value(kAXRoleAttribute) as? String
            if role == kAXSheetRole { return .sheet }
            guard role == kAXWindowRole else { return .notWindow }
            if try element.isTrue("AXFullScreen") { return .fullScreen }
            return try element.isTrue(kAXMinimizedAttribute) ? .minimized : .standard
        }
    }

    func isOnShownSpace(_ window: WindowHandle) throws(WindowAccessError) -> Bool {
        switch window {
        case .nifto(let window):
            return window.isOnActiveSpace
        case .other(let pid, let element):
            // macOS gives an app's focused window even on a Space that is not shown, but leaves it out of this list.
            let shown = try AXUIElementCreateApplication(pid).value(kAXWindowsAttribute) as? [AXUIElement]
            return shown?.contains { CFEqual($0, element) } ?? false
        }
    }

    func canResize(_ window: WindowHandle) throws(WindowAccessError) -> Bool {
        switch window {
        case .nifto(let window): window.styleMask.contains(.resizable)
        case .other(_, let element): try element.canSet(kAXSizeAttribute)
        }
    }

    func number(of window: WindowHandle) -> CGWindowID {
        switch window {
        case .nifto(let window): CGWindowID(exactly: window.windowNumber) ?? kCGNullWindowID
        case .other(_, let element): identity.number(of: element)
        }
    }

    func frame(of window: WindowHandle) throws(WindowAccessError) -> CGRect {
        switch window {
        case .nifto(let window):
            return CoordinateFlip.flip(window.frame, mainScreenHeight: ScreenList.mainHeight)
        case .other(_, let element):
            var frame = CGRect.zero
            guard let position = try element.axValue(kAXPositionAttribute),
                let size = try element.axValue(kAXSizeAttribute),
                AXValueGetValue(position, .cgPoint, &frame.origin), AXValueGetValue(size, .cgSize, &frame.size)
            else { throw .failed }
            return frame
        }
    }

    func setSize(_ size: CGSize, of window: WindowHandle) throws(WindowAccessError) {
        switch window {
        case .nifto(let niftoWindow):
            // `setFrame` does not apply the window's minimum size.
            let allowed = CGSize(
                width: max(size.width, niftoWindow.minSize.width), height: max(size.height, niftoWindow.minSize.height))
            set(CGRect(origin: try frame(of: window).origin, size: allowed), of: niftoWindow)
        case .other(_, let element):
            var size = size
            try element.set(kAXSizeAttribute, to: AXValueCreate(.cgSize, &size))
        }
    }

    func setPosition(_ position: CGPoint, of window: WindowHandle) throws(WindowAccessError) {
        switch window {
        case .nifto(let niftoWindow):
            set(CGRect(origin: position, size: niftoWindow.frame.size), of: niftoWindow)
        case .other(_, let element):
            var position = position
            try element.set(kAXPositionAttribute, to: AXValueCreate(.cgPoint, &position))
        }
    }

    private func set(_ frame: CGRect, of window: NSWindow) {
        window.setFrame(CoordinateFlip.flip(frame, mainScreenHeight: ScreenList.mainHeight), display: true)
    }

    func isEnhancedUIOn(for window: WindowHandle) throws(WindowAccessError) -> Bool {
        guard case .other(let pid, _) = window else { return false }
        return try AXUIElementCreateApplication(pid).isTrue(Self.enhancedUI)
    }

    func setEnhancedUI(_ isOn: Bool, for window: WindowHandle) throws(WindowAccessError) {
        guard case .other(let pid, _) = window else { return }
        try AXUIElementCreateApplication(pid).set(Self.enhancedUI, to: isOn as CFBoolean)
    }
}

extension WindowAccessError {
    init(_ error: AXError) {
        switch error {
        case .apiDisabled: self = .noPermission
        case .cannotComplete: self = .appNotAnswering
        default: self = .failed
        }
    }
}

extension AXUIElement {
    fileprivate func value(_ attribute: String) throws(WindowAccessError) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        switch error {
        case .success: return value
        case .noValue, .attributeUnsupported: return nil
        default: throw WindowAccessError(error)
        }
    }

    fileprivate func isTrue(_ attribute: String) throws(WindowAccessError) -> Bool {
        try value(attribute) as? Bool ?? false
    }

    fileprivate func element(_ attribute: String) throws(WindowAccessError) -> AXUIElement? {
        try value(attribute, ofType: AXUIElementGetTypeID()).map { unsafeDowncast($0, to: AXUIElement.self) }
    }

    fileprivate func axValue(_ attribute: String) throws(WindowAccessError) -> AXValue? {
        try value(attribute, ofType: AXValueGetTypeID()).map { unsafeDowncast($0, to: AXValue.self) }
    }

    // Swift refuses `as?` to a Core Foundation type: the type is checked by its identifier.
    private func value(_ attribute: String, ofType type: CFTypeID) throws(WindowAccessError) -> CFTypeRef? {
        guard let found = try value(attribute), CFGetTypeID(found) == type else { return nil }
        return found
    }

    fileprivate func canSet(_ attribute: String) throws(WindowAccessError) -> Bool {
        var canSet = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(self, attribute as CFString, &canSet)
        switch error {
        case .success: return canSet.boolValue
        case .noValue, .attributeUnsupported: return false
        default: throw WindowAccessError(error)
        }
    }

    fileprivate func set(_ attribute: String, to value: CFTypeRef?) throws(WindowAccessError) {
        guard let value else { throw .failed }
        let error = AXUIElementSetAttributeValue(self, attribute as CFString, value)
        guard error == .success else { throw WindowAccessError(error) }
    }
}
