// SPDX-License-Identifier: GPL-3.0-or-later

import Testing

@testable import NiftoCore

@Suite("OutputLog")
struct OutputLogTests {

    @Test func splitsChunksIntoLines() {
        var log = OutputLog()
        log.append("one\ntw")
        log.append("o\nthree")
        #expect(log.lines.map(\.text) == ["one", "two"])
        #expect(log.partialLine == "three")
        #expect(log.text == "one\ntwo\nthree")
        #expect(log.displayLines.count == 3)
    }

    @Test func keepsOnlyTheLastStateOfAProgressLine() {
        var log = OutputLog()
        log.append("10%\r50%\r100%\n")
        #expect(log.lines.map(\.text) == ["100%"])
    }

    @Test func dropsOldestLinesOverTheLimit() {
        var log = OutputLog(maxLines: 3)
        log.append("a\nb\nc\nd\ne\n")
        #expect(log.lines.map(\.text) == ["c", "d", "e"])
        #expect(log.lines.first?.id == 2)  // ids stay stable
    }

    /// The view scrolls to `lastID`: it must be the unfinished line when there is one, so
    /// a progress bar still being drawn stays in view.
    @Test func lastIDPointsAtTheLastVisibleLine() {
        var log = OutputLog()
        #expect(log.lastID == nil)
        log.append("one\n")
        #expect(log.lastID == 0)
        log.append("tw")
        #expect(log.lastID == 1)
        #expect(log.lastID == log.displayLines.last?.id)
    }

    @Test func showsAProgressLineWaitingForItsNextState() {
        var log = OutputLog()
        log.append("10%\r50%\r")
        #expect(log.displayLines.map(\.text) == ["50%"])
    }

    @Test
    func treatsCarriageReturnNewlineAsALineEnd() {
        var log = OutputLog()
        log.append("a\r\nb\r\n")
        #expect(log.lines.map(\.text) == ["a", "b"])
        // Split between two chunks too.
        log.append("c\r")
        log.append("\nd")
        #expect(log.displayLines.map(\.text) == ["a", "b", "c", "d"])
    }

    @Test
    func aRedrawSplitAcrossChunksReplacesTheLine() {
        var log = OutputLog()
        log.append("50%\r")
        log.append("60%")
        #expect(log.displayLines.map(\.text) == ["60%"])
    }

    @Test func appendsAnotherLog() {
        var other = OutputLog()
        other.append("a\n50%\r")
        var log = OutputLog()
        log.append("$ brew\n")
        log.append(other)
        log.append("60%")
        #expect(log.text == "$ brew\na\n60%")
    }

    @Test func dropsTheOldestLineAtOneOverTheLimit() {
        var log = OutputLog(maxLines: 3)
        log.append("a\nb\nc\nd\n")
        #expect(log.lines.map(\.text) == ["b", "c", "d"])
    }

    @Test func clears() {
        var log = OutputLog()
        log.append("x\ny")
        log.clear()
        #expect(log.isEmpty)
    }
}
