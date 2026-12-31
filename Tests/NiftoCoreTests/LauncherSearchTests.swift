// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("LauncherSearch")
struct LauncherSearchTests {
    private func quality(_ typed: String, _ names: String..., aliases: [String] = []) -> MatchQuality? {
        TypedText(typed)?.quality(names: names.map(SearchText.init), aliases: aliases.map(SearchText.init))
    }

    private func item(_ title: String, otherNames: [String] = [], aliases: [String] = []) -> LauncherItem {
        LauncherItem(id: title, title: title, otherNames: otherNames, aliases: aliases)
    }

    private func ids(
        _ typed: String, in items: [LauncherItem], counts: [String: Int] = [:], running: Set<String> = []
    ) -> [String] {
        LauncherSearch(items).ids(matching: typed, counts: counts, running: running)
    }

    // MARK: What matches, and how

    @Test(arguments: [
        ("saf", "Safari", MatchQuality.startOfName),
        ("SAF", "Safari", .startOfName),
        ("sàf", "Safari", .startOfName),
        ("reglages", "Réglages Système", .startOfName),
        ("设置", "系统设置", .contains),
        ("coeur", "Cœur", .exactName),
        ("wifi", "Wi-Fi", .exactName),
        ("wi-fi", "Wi-Fi", .exactName),
        ("wi fi", "Wi-Fi", .startsOfWords),
        ("economiseur", "Réglages de l’économiseur", .startsOfWords),
        ("vsc", "Visual Studio Code", .initials),
        ("vs", "Visual Studio Code", .initials),
        ("te", "TextEdit", .startOfName),
        ("code", "Visual Studio Code", .startsOfWords),
        ("code", "Xcode", .contains),
        ("studio vis", "Visual Studio Code", .startsOfWords),
        ("  studio  vis  ", "Visual Studio Code", .startsOfWords),
        ("s st", "Studio Safari", .startsOfWords),
        ("st s", "Studio Safari", .startsOfWords),
        ("text edit", "TextEdit", .startsOfWords),
        ("al stu", "Visual Studio Code", .contains),
        ("whatsapp", "\u{200E}WhatsApp", .exactName),
        ("reglages systeme", "Réglages\u{A0}Système", .exactName),
        ("\u{30AC}", "\u{30AB}\u{3099}レージ", .startOfName),
        ("\u{30AB}\u{3099}", "\u{30AC}レージ", .startOfName),
        ("ह", "हिन्दी", .startOfName),
        ("яд", "Яндекс Диск", .initials),
        ("\u{30AC}ス", "\u{30AC}レージ スタジオ", .initials),  // one letter, two code points
        ("हक", "हिन्दी किताब", .initials),
        ("الت", "التقويم", .startOfName),
    ])
    func finds(_ typed: String, _ name: String, _ expected: MatchQuality) {
        #expect(quality(typed, name) == expected)
    }

    @Test(arguments: [
        ("oe", "Voice Memos"),
        ("sc", "Visual Studio Code"),  // initials that skip the first word
        ("vscx", "Visual Studio Code"),
        ("studio studio", "Visual Studio Code"),
        ("studio x", "Visual Studio Code"),
        ("sfr", "Safari"),
        ("lodz", "Łódź"),
        ("c++", "Calculator"),
        ("safaris", "Safari"),
    ])
    func findsNothing(_ typed: String, in name: String) {
        #expect(quality(typed, name) == nil)
    }

    @Test(arguments: ["", "   ", "-", "’", "\u{200E}", "\u{A0}"])
    func aTextOfWhichNothingIsLeftFindsNothing(_ typed: String) {
        #expect(ids(typed, in: [item("Safari", aliases: ["", "-"]), item("-")]).isEmpty)
    }

    @Test(arguments: [
        String(repeating: "a", count: 10_000), Array(repeating: "a", count: 5_000).joined(separator: " "),
    ])
    func aLongPastedTextFindsNothing(_ typed: String) {
        #expect(ids(typed, in: [item("a a a"), item("aaaa")]).isEmpty)
    }

    @Test func anAliasMatchesWholeOnly() {
        #expect(quality("notes", "Bear", aliases: ["Notes"]) == .exactAlias)
        #expect(quality("note", "Bear", aliases: ["Notes"]) == nil)
        #expect(quality("bear", "Bear", aliases: ["Bear"]) == .exactAlias)
    }

    @Test func theBestOfTheNamesCounts() {
        #expect(quality("code", "Xcode", "Code") == .exactName)
        #expect(quality("code", "Code", "Xcode") == .exactName)
        #expect(quality("studio code", "Studio", "Code") == nil)
    }

    // MARK: The order

    @Test func startOfAWordComesBeforeContains() {
        #expect(ids("code", in: [item("Xcode"), item("Visual Studio Code")]) == ["Visual Studio Code", "Xcode"])
        // A count does not take a result out of its group.
        #expect(
            ids("code", in: [item("Xcode"), item("Visual Studio Code")], counts: ["Xcode": 50])
                == ["Visual Studio Code", "Xcode"])
    }

    @Test func theCountComesBeforeTheQuality() {
        let items = [item("CodeEdit"), item("Visual Studio Code")]
        #expect(ids("code", in: items) == ["CodeEdit", "Visual Studio Code"])
        #expect(ids("code", in: items, counts: ["Visual Studio Code": 90]) == ["Visual Studio Code", "CodeEdit"])
    }

    @Test func theCountComesBeforeWhatRuns() {
        let items = [item("Mail"), item("Maps")]
        #expect(ids("ma", in: items) == ["Mail", "Maps"])
        #expect(ids("ma", in: items, running: ["Maps"]) == ["Maps", "Mail"])
        #expect(ids("ma", in: items, counts: ["Mail": 1], running: ["Maps"]) == ["Mail", "Maps"])
    }

    @Test func whatRunsComesBeforeTheQuality() {
        let items = [item("CodeEdit"), item("Visual Studio Code")]
        #expect(ids("code", in: items, running: ["Visual Studio Code"]) == ["Visual Studio Code", "CodeEdit"])
    }

    @Test func theQualityComesBeforeTheName() {
        let items = [item("Abacus Visit Sun"), item("Visual Studio"), item("Vsync")]
        #expect(ids("vs", in: items) == ["Vsync", "Visual Studio"])
        #expect(ids("vis", in: items) == ["Visual Studio", "Abacus Visit Sun"])
        // Initials of the first, start of a word of the second.
        #expect(ids("vs", in: [item("Alpha Vsync"), item("Visual Studio")]) == ["Alpha Vsync", "Visual Studio"])
        #expect(ids("vs", in: [item("Zeta Vsync"), item("Visual Studio")]) == ["Zeta Vsync", "Visual Studio"])
    }

    @Test func theCountComesBeforeTheQualityForInitialsToo() {
        let items = [item("Vsync"), item("Visual Studio")]
        #expect(ids("vs", in: items, counts: ["Visual Studio": 1]) == ["Visual Studio", "Vsync"])
    }

    @Test func anExactAliasThenAnExactNameComeFirst() {
        let items = [item("Stickies Notes"), item("Notes"), item("Bear", aliases: ["notes"])]
        #expect(ids("notes", in: items, counts: ["Stickies Notes": 50]) == ["Bear", "Notes", "Stickies Notes"])
        #expect(
            ids("notes", in: items, counts: ["Stickies Notes": 50, "Notes": 60]) == ["Bear", "Notes", "Stickies Notes"])
        #expect(ids("note", in: items) == ["Notes", "Stickies Notes"])
    }

    @Test func anExactNameIgnoresWhatIsInvisible() {
        let items = [item("WhatsApp Beta"), item("\u{200E}WhatsApp")]
        #expect(ids("whatsapp", in: items, counts: ["WhatsApp Beta": 50]) == ["\u{200E}WhatsApp", "WhatsApp Beta"])
    }

    @Test func aThingFoundByTwoNamesIsListedOnceByTheBest() {
        let items = [item("Visual Studio Code"), item("Xcode", otherNames: ["Code"])]
        #expect(ids("code", in: items, counts: ["Visual Studio Code": 90]) == ["Xcode", "Visual Studio Code"])
    }

    @Test func equalResultsAreSortedByNameThenById() {
        let sameName = (10..<30).map { LauncherItem(id: "id\($0)", title: "App 2") }
        let others = [10, 9, 1].map { item("App \($0)") }
        let expected = ["App 1"] + sameName.map(\.id) + ["App 9", "App 10"]
        for _ in 0..<20 {
            #expect(ids("app", in: (sameName + others).shuffled()) == expected)
        }
    }

    @Test func aCountThatChangesNeedsNoNewPreparation() {
        let search = LauncherSearch([item("Mail"), item("Maps")])
        #expect(search.ids(matching: "ma", counts: ["Mail": 1], running: []) == ["Mail", "Maps"])
        #expect(search.ids(matching: "ma", counts: ["Mail": 1, "Maps": 2], running: []) == ["Maps", "Mail"])
    }
}
