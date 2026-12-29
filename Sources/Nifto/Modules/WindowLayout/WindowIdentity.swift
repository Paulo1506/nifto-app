// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import ApplicationServices

/// Tells two windows apart while Nifto runs. The function that gives a window's number is private: without it, or
/// without an answer, an element equal to one already seen is the same window.
final class WindowIdentity {
    typealias ReadNumber = @MainActor (AXUIElement) -> CGWindowID?

    private let readNumber: ReadNumber
    private var seen: [(element: AXUIElement, number: CGWindowID)] = []

    init(readNumber: @escaping ReadNumber = WindowIdentity.systemNumber) {
        self.readNumber = readNumber
    }

    func number(of element: AXUIElement) -> CGWindowID {
        if let number = readNumber(element) { return number }
        if let known = seen.first(where: { CFEqual($0.element, element) }) { return known.number }
        // From the largest down, far from the numbers macOS gives (112033 on 27.0.1).
        let number = CGWindowID.max - CGWindowID(seen.count)
        seen.append((element, number))
        return number
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let getWindow: GetWindow? = {
        let anyLoadedLibrary = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        return dlsym(anyLoadedLibrary, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindow.self) }
    }()

    static func systemNumber(of element: AXUIElement) -> CGWindowID? {
        var number: CGWindowID = 0
        guard let getWindow, getWindow(element, &number) == .success else { return nil }
        return number
    }
}
