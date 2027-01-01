// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("Choice counts", .serialized)
struct ChoiceCountsTests {
    private static let key = "launcher.counts"

    private let temporary: TemporaryDefaults
    private var defaults: UserDefaults { temporary.defaults }
    private var stored: [String: Int]? { defaults.dictionary(forKey: Self.key) as? [String: Int] }

    init() throws {
        temporary = try TemporaryDefaults()
    }

    @Test func eachChoiceAddsOne() {
        let counts = ChoiceCounts(defaults: defaults)
        for _ in 0..<3 { counts.add(.command(id: "chosen")) }
        #expect(counts.byID == ["command:chosen": 3])
    }

    @Test func countsAreReadByALaterReader() {
        let first = ChoiceCounts(defaults: defaults)
        for _ in 0..<3 { first.add(.command(id: "chosen")) }
        #expect(ChoiceCounts(defaults: defaults).byID == ["command:chosen": 3])
    }

    @Test func countsReachTheRanking() {
        let search = LauncherSearch([
            LauncherItem(id: "command:a", title: "Mail A"),
            LauncherItem(id: "command:b", title: "Mail B"),
        ])
        let counts = ChoiceCounts(defaults: defaults)
        #expect(search.ids(matching: "mail", counts: counts.byID, running: []) == ["command:a", "command:b"])
        counts.add(.command(id: "b"))
        #expect(search.ids(matching: "mail", counts: counts.byID, running: []) == ["command:b", "command:a"])
    }

    @Test func allAreHalvedWhenOneReaches100() {
        defaults.set(["command:a": 98, "command:b": 7, "command:c": 1], forKey: Self.key)
        let counts = ChoiceCounts(defaults: defaults)
        counts.add(.command(id: "a"))
        #expect(stored == ["command:a": 99, "command:b": 7, "command:c": 1])
        counts.add(.command(id: "a"))
        #expect(stored == ["command:a": 50, "command:b": 3])
    }

    // MARK: What is counted

    @Test(arguments: [LauncherResult.file, .folder, .calculation, .conversion])
    func notCounted(_ result: LauncherResult) {
        ChoiceCounts(defaults: defaults).add(result)
        #expect(defaults.object(forKey: Self.key) == nil)
    }

    @Test(
        arguments: [
            (.app(bundleID: "com.apple.Safari", fileName: "Safari.app"), "app:com.apple.Safari/Safari.app"),
            (.app(bundleID: nil, fileName: "Old Tool.app"), "app:/Old Tool.app"),
            (.command(id: "homebrew.update"), "command:homebrew.update"),
            (
                .link(
                    UUID(
                        uuid: (
                            0xE6, 0x21, 0xE1, 0xF8, 0xC3, 0x6C, 0x49, 0x5A, 0x93, 0xFC, 0x0C, 0x24, 0x7A, 0x3E, 0x6E,
                            0x5F
                        ))),
                "link:E621E1F8-C36C-495A-93FC-0C247A3E6E5F"
            ),
            (
                .settingsPane(extensionID: "com.apple.Sound-Settings.extension"),
                "pane:com.apple.Sound-Settings.extension"
            ),
            (.emoji("👩‍💻"), "emoji:👩‍💻"),
        ] as [(LauncherResult, String)])
    func countedUnder(_ result: LauncherResult, _ id: String) {
        ChoiceCounts(defaults: defaults).add(result)
        #expect(stored == [id: 1])
    }

    @Test func twoVersionsOfAnAppAreCountedApart() {
        let counts = ChoiceCounts(defaults: defaults)
        counts.add(.app(bundleID: "com.apple.dt.Xcode", fileName: "Xcode.app"))
        counts.add(.app(bundleID: "com.apple.dt.Xcode", fileName: "Xcode-beta.app"))
        #expect(stored == ["app:com.apple.dt.Xcode/Xcode.app": 1, "app:com.apple.dt.Xcode/Xcode-beta.app": 1])
    }

    // MARK: Erase

    @Test func eraseRemovesEverything() {
        let counts = ChoiceCounts(defaults: defaults)
        counts.add(.command(id: "a"))
        counts.add(.command(id: "a"))
        counts.eraseAll()
        #expect(counts.byID.isEmpty)
        #expect(defaults.object(forKey: Self.key) == nil)
        counts.add(.command(id: "a"))
        #expect(stored == ["command:a": 1])
    }

    @Test func anotherReaderDoesNotBringErasedCountsBack() throws {
        let eraser = ChoiceCounts(defaults: defaults)
        let other = ChoiceCounts(defaults: defaults)
        eraser.add(.command(id: "a"))
        eraser.add(.command(id: "b"))
        try #require(eraser.byID.count == 2)
        try #require(other.byID.count == 2)
        eraser.eraseAll()
        #expect(other.byID.isEmpty)
        other.add(.command(id: "a"))
        #expect(stored == ["command:a": 1])
    }

    // MARK: Stored values Nifto did not write

    private enum Unreadable: CaseIterable {
        case text, zero, negative, hundred, largest

        var value: Any {
            switch self {
            case .text: "7"
            case .zero: 0
            case .negative: -2
            case .hundred: 100
            case .largest: Int.max
            }
        }
    }

    @Test(arguments: Unreadable.allCases)
    private func unreadableEntryCountsAsZero(_ entry: Unreadable) {
        let dictionary: [String: Any] = ["command:good": 7, "command:bad": entry.value]
        let counts = ChoiceCounts(defaults: defaults)

        defaults.set(dictionary, forKey: Self.key)
        #expect(counts.byID == ["command:good": 7])
        counts.add(.command(id: "bad"))
        #expect(stored == ["command:good": 7, "command:bad": 1])

        defaults.set(dictionary, forKey: Self.key)
        counts.add(.command(id: "other"))
        #expect(stored == ["command:good": 7, "command:other": 1])
    }

    @Test func valueThatIsNotADictionaryIsReplaced() {
        defaults.set(["command:a"], forKey: Self.key)
        let counts = ChoiceCounts(defaults: defaults)
        #expect(counts.byID.isEmpty)
        counts.add(.command(id: "a"))
        #expect(stored == ["command:a": 1])
    }

    // MARK: Most chosen

    @Test func mostChosenFirstThenByID() {
        defaults.set(
            [
                "command:j": 2, "command:c": 5, "command:f": 5, "command:a": 1, "command:e": 5,
                "command:h": 99, "command:b": 5, "command:g": 5, "command:d": 5, "command:i": 40,
            ], forKey: Self.key)
        #expect(
            ChoiceCounts(defaults: defaults).mostChosenIDs == [
                "command:h", "command:i", "command:b", "command:c", "command:d",
                "command:e", "command:f", "command:g", "command:j", "command:a",
            ])
    }
}
