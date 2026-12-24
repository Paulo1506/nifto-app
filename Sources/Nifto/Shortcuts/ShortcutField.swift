// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import NiftoCore
import SwiftUI

/// The field that shows an action's shortcut and records a new one, on a click or with the space bar.
///
/// In AppKit, because a key press in SwiftUI has no key code.
struct ShortcutField: NSViewRepresentable {
    let recording: ShortcutRecording
    /// The shortcut the action has now, `nil` for none.
    let combo: KeyCombo?

    func makeNSView(context: Context) -> RecorderNSView {
        RecorderNSView(recording: recording)
    }

    /// SwiftUI calls it again when what it reads in `recording` changes.
    func updateNSView(_ view: RecorderNSView, context: Context) {
        view.show(recording, combo: combo)
    }

    /// The width offered, never less than the text needs.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: RecorderNSView, context: Context) -> CGSize? {
        let ideal = view.intrinsicContentSize
        guard let width = proposal.width, width.isFinite else { return ideal }
        return CGSize(width: max(width, ideal.width), height: ideal.height)
    }
}

final class RecorderNSView: NSView {
    private static let minimumSize = NSSize(width: 90, height: 24)
    private static let buttonSize: CGFloat = 16
    private static let spacing: CGFloat = 4
    /// The corners of the system field, as seen on macOS 27.
    private static let cornerRadius: CGFloat = 6

    private var recording: ShortcutRecording
    private let background = NSTextField()
    private let label = NSTextField(labelWithString: "")
    private let clearButton = NSButton()
    /// Watches the clicks while listening.
    private var clickMonitor: Any?

    init(recording: ShortcutRecording) {
        self.recording = recording
        super.init(frame: NSRect(origin: .zero, size: Self.minimumSize))
        setUpSubviews()
        setAccessibilityElement(true)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.button)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Made in code only")
    }

    func show(_ recording: ShortcutRecording, combo: KeyCombo?) {
        if recording !== self.recording {
            self.recording.endWithoutChange()
            self.recording = recording
        }
        let showsShortcut = combo != nil && recording.state == .idle
        label.stringValue = recording.fieldText(for: combo)
        label.textColor = showsShortcut ? .labelColor : .secondaryLabelColor
        // While listening, Delete clears, and the text needs the room.
        clearButton.isHidden = !showsShortcut
        setAccessibilityLabel(recording.accessibilityLabel(for: combo))
        setAccessibilityCustomActions(showsShortcut ? [clearAction] : [])
        watchClicks(recording.state == .listening)
    }

    /// Takes the keyboard, then listens.
    func beginRecording() {
        guard window?.makeFirstResponder(self) == true else { return }
        recording.start()
        watchClicks(true)
    }

    // MARK: Size and drawing

    override var intrinsicContentSize: NSSize {
        // The same room on both sides: the text is in the middle.
        let side = clearButton.isHidden ? 2 * Self.spacing : Self.buttonSize + 2 * Self.spacing
        let width = ceil(label.intrinsicContentSize.width) + 2 * side
        return NSSize(width: max(Self.minimumSize.width, width), height: Self.minimumSize.height)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
    }

    private func setUpSubviews() {
        // Empty: it only draws the look of a text field.
        background.isEditable = false
        background.isSelectable = false
        background.isBezeled = true
        background.bezelStyle = .roundedBezel
        label.alignment = .center
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearButton.isBordered = false
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.toolTip = String(localized: "Clear Shortcut")
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.refusesFirstResponder = true
        for view in [background, label, clearButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.spacing),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            clearButton.heightAnchor.constraint(equalToConstant: Self.buttonSize),
        ])
    }

    // MARK: Starting

    override var acceptsFirstResponder: Bool { true }

    /// The whole field is one button, except the ×.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === clearButton ? clearButton : self
    }

    override func mouseDown(with event: NSEvent) {
        beginRecording()
    }

    /// The window needs the keyboard: without it, no key would arrive, and nothing would end the recording. macOS may
    /// give it late or not at all; pressing again then starts.
    override func accessibilityPerformPress() -> Bool {
        NSApp.activate()
        window?.makeKey()
        guard window?.isKeyWindow == true else { return false }
        beginRecording()
        return true
    }

    private var clearAction: NSAccessibilityCustomAction {
        NSAccessibilityCustomAction(
            name: String(localized: "Clear Shortcut"), target: self, selector: #selector(clearShortcut))
    }

    @objc private func clearShortcut() -> Bool {
        recording.clear()
        return true
    }

    // MARK: Keys

    /// AppKit asks the window's views before the menus: without this, ⌘Q would quit while the user records.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording.state == .listening else { return false }
        record(KeyCombo(event), isRepeat: event.isARepeat)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let press = KeyCombo(event)
        if recording.state == .listening {
            record(press, isRepeat: event.isARepeat)
        } else if press == KeyCombo(keyCode: UInt32(kVK_Space), modifiers: []) {
            beginRecording()
        } else {
            super.keyDown(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard recording.state == .listening else { return super.flagsChanged(with: event) }
        recording.hold(KeyModifiers(event.modifierFlags))
    }

    private func record(_ press: KeyCombo, isRepeat: Bool) {
        // A key still held down, such as the space bar that started the recording.
        guard !isRepeat else { return }
        guard recording.handle(press) == .passFocus else { return }
        if press.modifiers.contains(.shift) {
            window?.selectKeyView(preceding: self)
        } else {
            window?.selectKeyView(following: self)
        }
    }

    // MARK: Leaving

    // Every way out must end the recording: Nifto's shortcuts are paused until then.

    override func resignFirstResponder() -> Bool {
        recording.endWithoutChange()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let names = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification]
        for name in names {
            NotificationCenter.default.removeObserver(self, name: name, object: window)
            guard let newWindow else { continue }
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowWasLeft), name: name, object: newWindow)
        }
        if newWindow == nil { endRecording() }
    }

    @objc private func windowWasLeft() {
        endRecording()
    }

    private func endRecording() {
        recording.endWithoutChange()
        watchClicks(false)
    }

    /// A click on an empty place of the window does not move the keyboard focus, so it must be seen here.
    private func watchClicks(_ isWatching: Bool) {
        if isWatching, clickMonitor == nil {
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                self?.endRecordingIfOutside(event)
                return event
            }
        } else if !isWatching, let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    private func endRecordingIfOutside(_ event: NSEvent) {
        let isInside = event.window === window && bounds.contains(convert(event.locationInWindow, from: nil))
        if !isInside { endRecording() }
    }
}

extension KeyCombo {
    fileprivate init(_ event: NSEvent) {
        self.init(keyCode: UInt32(event.keyCode), modifiers: KeyModifiers(event.modifierFlags))
    }
}

extension KeyModifiers {
    /// ⌃⌥⇧⌘ only: an arrow also carries flags that say it is an arrow, which its key code already does.
    fileprivate init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}
