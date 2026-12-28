// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import NiftoCore
import NiftoTestSupport
import Observation
import SwiftUI
import Testing

@testable import Nifto

/// What the first field shows, as a module would hold it.
@Observable
private final class Shown {
    var recording: ShortcutRecording
    var combo: KeyCombo?

    init(recording: ShortcutRecording) {
        self.recording = recording
    }
}

private struct Page: View {
    let shown: Shown
    let second: ShortcutRecording

    var body: some View {
        VStack {
            ShortcutField(recording: shown.recording, combo: shown.combo).frame(width: 150)
            ShortcutField(recording: second, combo: nil).frame(width: 150)
        }
    }
}

/// A window that says whether it has the keyboard: one that is never shown does not get it.
private final class FakeKeyWindow: NSWindow {
    var hasKeyboard = true
    override var isKeyWindow: Bool { hasKeyboard }

    private(set) var unhandledKeys = 0
    /// AppKit beeps here, for a key that nothing handles: the tests must stay silent.
    override func noResponder(for eventSelector: Selector) { unhandledKeys += 1 }
}

/// The field in a window that is never shown, with events made by the test.
@MainActor
@Suite("ShortcutField", .serialized)
final class ShortcutFieldTests {
    private let fixture = RecordingFixture()
    private let shown: Shown
    private let recording: ShortcutRecording
    private let window: FakeKeyWindow
    private let field: RecorderNSView
    private let secondField: RecorderNSView

    init() throws {
        _ = NSApplication.shared
        recording = fixture.makeRecording()
        shown = Shown(recording: recording)
        window = FakeKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Page(shown: shown, second: fixture.makeRecording()))
        host.frame = NSRect(x: 0, y: 100, width: 300, height: 100)
        // The bottom half of the window is empty.
        window.contentView?.addSubview(host)
        host.layoutSubtreeIfNeeded()
        // AppKit does it by itself only when the page is the whole content of the window.
        window.recalculateKeyViewLoop()
        let fields = Self.all(RecorderNSView.self, in: host)
        try #require(fields.count == 2)
        (field, secondField) = (fields[0], fields[1])
    }

    /// Swift Testing can release the suite off the main thread. The window is then destroyed later, on the main thread,
    /// and a weak reference taken to it in between stops the process. Isolated, it stays alive until the main thread
    /// releases it.
    isolated deinit {}

    private static func all<Found: NSView>(_ type: Found.Type, in view: NSView) -> [Found] {
        if let found = view as? Found { return [found] }
        return view.subviews.flatMap { all(type, in: $0) }
    }

    /// The text in the field: its other text field only draws the background.
    private var shownText: String? {
        Self.all(NSTextField.self, in: field).map(\.stringValue).first { !$0.isEmpty }
    }

    private func press(
        _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], characters: String = "x", isRepeat: Bool = false
    ) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat,
                keyCode: keyCode))
    }

    private func mouseDown(at point: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// Through the app, as a real click: the app's event monitors see it first.
    private func click(at point: NSPoint) throws {
        NSApp.sendEvent(try mouseDown(at: point))
    }

    private var middleOfTheField: NSPoint {
        field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
    }

    @Test func clickStartsWithTheFocus() throws {
        field.mouseDown(with: try mouseDown(at: middleOfTheField))
        #expect(recording.state == .listening)
        #expect(window.firstResponder === field)
    }

    /// The whole field is one button, except the ×.
    @Test func clicksReachTheFieldOrItsButton() async throws {
        let button = try #require(Self.all(NSButton.self, in: field).first)
        shown.combo = KeyCombo(keyCode: 123, modifiers: .control)
        #expect(try await waitUntil { !button.isHidden })
        field.layoutSubtreeIfNeeded()
        func target(_ view: NSView) -> NSView? {
            let middle = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            return window.contentView?.hitTest(view.convert(middle, to: window.contentView))
        }
        #expect(target(field) === field)
        #expect(target(button) === button)
    }

    @Test func voiceOverPressStarts() {
        #expect(field.accessibilityPerformPress())
        #expect(recording.state == .listening)
    }

    /// macOS can refuse to bring the app forward: the keys would go elsewhere, with the shortcuts paused.
    @Test func voiceOverPressWithoutTheKeyboardDoesNotStart() {
        window.hasKeyboard = false
        #expect(!field.accessibilityPerformPress())
        #expect(recording.state == .idle)
        #expect(fixture.shortcutsWork)
    }

    /// The next field has the keyboard, but does not listen: only a click or Space starts it.
    @Test func tabMovesToTheNextField() throws {
        field.beginRecording()
        field.keyDown(with: try press(48, characters: "\t"))
        #expect(window.firstResponder === secondField)
        #expect(fixture.shortcutsWork)

        secondField.beginRecording()
        secondField.keyDown(with: try press(48, .shift, characters: "\u{19}"))
        #expect(window.firstResponder === field)
        #expect(fixture.shortcutsWork)
    }

    /// VoiceOver can clear a field while another one listens: the pause belongs to that one.
    @Test func clearingAnotherFieldKeepsThePause() throws {
        field.beginRecording()
        let button = try #require(Self.all(NSButton.self, in: secondField).first)
        button.performClick(nil)
        #expect(fixture.changes == [nil])
        #expect(recording.state == .listening)
        #expect(!fixture.shortcutsWork)
    }

    /// SwiftUI can give the same field to another action.
    @Test func anotherActionInTheFieldEndsTheRecording() async throws {
        field.beginRecording()
        shown.recording = fixture.makeRecording()
        #expect(try await waitUntil { recording.state == .idle })
        #expect(fixture.shortcutsWork)
    }

    @Test func commandKeysReachTheListeningField() throws {
        let quit = try press(12, .command, characters: "q")
        window.makeFirstResponder(field)
        #expect(!window.performKeyEquivalent(with: quit))
        #expect(fixture.changes.isEmpty)

        field.beginRecording()
        #expect(window.performKeyEquivalent(with: quit))
        #expect(fixture.changes == [KeyCombo(keyCode: 12, modifiers: .command)])
    }

    @Test func spaceStarts() throws {
        window.makeFirstResponder(field)
        #expect(recording.state == .idle)
        // Not for the field: the key goes on to the window.
        field.keyDown(with: try press(49, .control, characters: " "))
        #expect(recording.state == .idle)
        #expect(window.unhandledKeys == 1)
        field.keyDown(with: try press(49, characters: " "))
        #expect(recording.state == .listening)
        // Space still held down: not a press to record, so no beep.
        field.keyDown(with: try press(49, characters: " ", isRepeat: true))
        #expect(fixture.beeps == 0)
    }

    @Test func arrowsKeepOnlyTheFourModifiers() throws {
        field.beginRecording()
        field.keyDown(with: try press(123, [.control, .option, .shift, .command, .function, .numericPad, .capsLock]))
        #expect(fixture.changes == [KeyCombo(keyCode: 123, modifiers: [.control, .option, .shift, .command])])
    }

    @Test func heldModifiersShow() throws {
        field.beginRecording()
        let event = try #require(
            NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: [.control, .option], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 58))
        field.flagsChanged(with: event)
        #expect(recording.heldModifiers == [.control, .option])
    }

    enum Leaving: CaseIterable { case focusElsewhere, otherWindow, windowClosed, viewRemoved }

    /// Each way to leave the field: none may keep the shortcuts paused.
    @Test(arguments: Leaving.allCases)
    func leavingEndsTheRecording(_ leaving: Leaving) {
        field.beginRecording()
        #expect(!fixture.shortcutsWork)
        switch leaving {
        case .focusElsewhere: window.makeFirstResponder(nil)
        // A window that is never shown is never key: the test posts what AppKit does.
        case .otherWindow: NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        case .windowClosed: window.close()
        case .viewRemoved: window.contentView = nil
        }
        #expect(recording.state == .idle)
        #expect(fixture.shortcutsWork)
        #expect(fixture.changes.isEmpty)
    }

    /// Another window losing the keyboard is not this field's business.
    @Test func anotherWindowDoesNotEndTheRecording() {
        field.beginRecording()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: NSWindow())
        #expect(recording.state == .listening)
        recording.endWithoutChange()
    }

    @Test func clickOutsideEndsTheRecording() throws {
        field.beginRecording()
        try click(at: middleOfTheField)
        #expect(recording.state == .listening)
        try click(at: NSPoint(x: middleOfTheField.x, y: 5))
        #expect(recording.state == .idle)
        #expect(fixture.shortcutsWork)
    }

    /// The same place, but in another window of the app.
    @Test func clickInAnotherWindowEndsTheRecording() throws {
        field.beginRecording()
        let other = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: middleOfTheField, modifierFlags: [], timestamp: 0,
                windowNumber: other.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSApp.sendEvent(event)
        #expect(recording.state == .idle)
    }

    @Test func viewFollowsTheRecording() async throws {
        let button = try #require(Self.all(NSButton.self, in: field).first)
        #expect(shownText == "None")
        #expect(button.isHidden)
        #expect(field.accessibilityRole() == .button)
        #expect(field.isAccessibilityEnabled())
        #expect(field.accessibilityCustomActions()?.isEmpty == true)

        shown.combo = KeyCombo(keyCode: 123, modifiers: [.control, .option])
        #expect(try await waitUntil { shownText == "⌃⌥←" })
        #expect(!button.isHidden)
        #expect(field.accessibilityCustomActions()?.map(\.name) == ["Clear Shortcut"])
        #expect(field.accessibilityLabel() == "Shortcut for Left: ⌃⌥←, click to change it")

        // While listening, Delete clears.
        recording.start()
        #expect(try await waitUntil { shownText == "Type the shortcut" })
        #expect(button.isHidden)

        recording.endWithoutChange()
        #expect(try await waitUntil { !button.isHidden })
        button.performClick(nil)
        #expect(fixture.changes == [nil])
        #expect(recording.state == .idle)
    }

    /// The page gives it less room than its text needs: the field grows, and the text is not cut.
    @Test(arguments: [nil, 40.0])
    func fieldGrowsWithItsText(offered: Double?) async throws {
        let host = NSHostingView(
            rootView: ShortcutField(recording: recording, combo: nil)
                .frame(width: offered.map { CGFloat($0) }).fixedSize(horizontal: offered == nil, vertical: true)
                .frame(width: 300, height: 60))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = try #require(Self.all(RecorderNSView.self, in: host).first)
        #expect(field.frame.width == 90)

        recording.start()
        #expect(
            try await waitUntil {
                host.layoutSubtreeIfNeeded()
                return field.frame.width > 90
            })
        #expect(field.frame.width == field.intrinsicContentSize.width)
        recording.endWithoutChange()
    }

    @Test func widthFollowsTheText() async throws {
        #expect(field.intrinsicContentSize == NSSize(width: 90, height: 24))
        recording.start()
        #expect(try await waitUntil { shownText == "Type the shortcut" })
        #expect(field.intrinsicContentSize.width > 90)
        recording.endWithoutChange()
    }
}
