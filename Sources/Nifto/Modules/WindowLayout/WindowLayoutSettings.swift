// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import os

@Observable
final class WindowLayoutSettings {
    static let marginRange = 0...40

    private static let marginKey = "window-layout.margin"
    private static let defaultMargin = 8
    private static let logger = Logger(subsystem: "io.github.paulo1506.nifto", category: "window-layout")

    @ObservationIgnored private let defaults: UserDefaults
    private var storedMargin: Int

    init(defaults: UserDefaults) {
        self.defaults = defaults
        storedMargin = Self.readMargin(in: defaults)
    }

    var margin: Int {
        get { storedMargin }
        set {
            storedMargin = Self.clamped(newValue)
            defaults.set(storedMargin, forKey: Self.marginKey)
        }
    }

    private static func readMargin(in defaults: UserDefaults) -> Int {
        guard let value = defaults.object(forKey: marginKey) else { return defaultMargin }
        // `as? Int` reads a stored `true` as 1.
        guard CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(), let margin = value as? Int else {
            logger.error("Cannot read \(marginKey, privacy: .public): the default margin is used")
            return defaultMargin
        }
        return clamped(margin)
    }

    private static func clamped(_ margin: Int) -> Int {
        min(max(margin, marginRange.lowerBound), marginRange.upperBound)
    }
}
