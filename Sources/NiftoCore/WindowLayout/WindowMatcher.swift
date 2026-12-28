// SPDX-License-Identifier: GPL-3.0-or-later

public struct LiveWindow: Equatable, Sendable {
    public let id: Int
    public let bundleID: String
    public let title: String
    public let isFullScreen: Bool

    public init(id: Int, bundleID: String, title: String, isFullScreen: Bool) {
        self.id = id
        self.bundleID = bundleID
        self.title = title
        self.isFullScreen = isFullScreen
    }
}

enum WindowMatcher {

    /// `live` goes from front to back.
    ///
    /// Titles first, for every window: one without its title must not take a window that another saved one recognises.
    static func pairs(saved: [SavedWindow], live: [LiveWindow]) -> [Int: LiveWindow] {
        let frontToBack = saved.indices.sorted { saved[$0].order < saved[$1].order }
        var free = live
        var pairs: [Int: LiveWindow] = [:]

        for index in frontToBack {
            let window = saved[index]
            if let match = free.firstIndex(where: { $0.bundleID == window.bundleID && $0.title == window.title }) {
                pairs[index] = free.remove(at: match)
            }
        }
        for index in frontToBack where pairs[index] == nil {
            if let match = free.firstIndex(where: { $0.bundleID == saved[index].bundleID }) {
                pairs[index] = free.remove(at: match)
            }
        }
        return pairs
    }
}
