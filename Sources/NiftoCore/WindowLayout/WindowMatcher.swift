// SPDX-License-Identifier: GPL-3.0-or-later

/// A window open now, which a saved window can be matched with.
public struct LiveWindow: Equatable, Sendable {
    /// Chosen by the caller, to find the window again from a step of the plan.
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

/// Finds which open window stands for each saved one.
enum WindowMatcher {

    /// The open window of each saved one, by its index in `saved`; a saved window with none left is absent.
    /// `live` goes from front to back.
    ///
    /// Titles go first, for every window: a window without its title must not take one that another
    /// saved window recognises. The others are paired in order, front window with front window.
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
