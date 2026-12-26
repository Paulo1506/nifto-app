// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import ApplicationServices
import Foundation
import Security

/// What the user lets Nifto do with the windows of other apps.
enum AccessibilityAccess: Equatable {
    case full
    /// Some apps only, a choice macOS offers since 27.3.
    case partial
    case none
}

/// What macOS says about accessibility, behind a protocol so that a test never asks the user anything.
protocol AccessibilityReading {
    /// Never asks the user.
    func read() -> AccessibilityAccess
    /// Asks the user, through macOS's own alert.
    func prompt()
    /// True for a build signed without a certificate: macOS no longer recognises it once the code changes.
    var isAdHocBuild: Bool { get }
}

struct LiveAccessibility: AccessibilityReading {
    /// Asks about every app at once. `nil` before macOS 27.3, which has no partial access.
    private static let everyApp: CFDictionary? = {
        // Looked up by name: the macOS 26 SDK, which Nifto also builds with, does not have these constants.
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
            let allApplications = constant("kAXTrustedCheckTargetAllApplications")
        else { return nil }
        return [target: allApplications] as CFDictionary
    }()

    func read() -> AccessibilityAccess {
        // Since macOS 27.3, also true when the user may have allowed a single app.
        guard AXIsProcessTrusted() else { return .none }
        guard let everyApp = Self.everyApp else { return .full }
        return AXIsProcessTrustedWithOptions(everyApp) ? .full : .partial
    }

    func prompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    var isAdHocBuild: Bool {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
            let flags = (information as? [CFString: Any])?[kSecCodeInfoFlags] as? UInt32
        else { return false }
        return SecCodeSignatureFlags(rawValue: flags).contains(.adhoc)
    }

    /// The value of a text constant of ApplicationServices, `nil` when this macOS does not have it.
    private static func constant(_ name: String) -> CFString? {
        let framework = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        // RTLD_NOLOAD: Nifto already links the framework, this only finds it.
        guard let handle = dlopen(framework, RTLD_LAZY | RTLD_NOLOAD) else { return nil }
        defer { dlclose(handle) }
        return dlsym(handle, name)?.load(as: CFString.self)
    }
}
