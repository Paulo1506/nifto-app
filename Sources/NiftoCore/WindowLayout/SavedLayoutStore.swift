// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Reads and writes the saved layouts in the settings.
///
/// Each layout is encoded on its own, so a damaged one, or one written by a later version of Nifto,
/// does not hide the others. It stays in the settings as it is.
public struct SavedLayoutStore {
    private static let key = "window-layout.savedLayouts"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The layouts in the order they were saved, and how many items could not be read.
    public func load() -> (layouts: [SavedLayout], unreadable: Int) {
        let items = storedItems
        let layouts = items.compactMap(Self.layout)
        return (layouts, items.count - layouts.count)
    }

    /// Replaces the readable layouts with `layouts`; the unreadable items go after them.
    /// Writes nothing if a layout cannot be encoded (JSON has no infinite number, for a frame).
    public func save(_ layouts: [SavedLayout]) throws {
        let encoder = JSONEncoder()
        let encoded: [Any] = try layouts.map { try encoder.encode($0) }
        defaults.set(encoded + storedItems.filter { Self.layout($0) == nil }, forKey: Self.key)
    }

    /// Not cast to `[Data]`: a single item of another type would make the whole list `nil`, and the
    /// next save would erase it.
    private var storedItems: [Any] {
        defaults.array(forKey: Self.key) ?? []
    }

    private static func layout(_ item: Any) -> SavedLayout? {
        guard let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SavedLayout.self, from: data)
    }
}
