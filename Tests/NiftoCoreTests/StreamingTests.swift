// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NiftoTestSupport
import Testing

@testable import NiftoCore

@Suite("UTF8ChunkDecoder")
struct UTF8ChunkDecoderTests {

    @Test func keepsASplitEmojiForTheNextChunk() {
        let bytes = Array("ok 🍺!".utf8)  // 🍺 is 4 bytes, starting at index 3
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Data(bytes[0..<5])) == "ok ")
        #expect(decoder.decode(Data(bytes[5...])) == "🍺!")
        #expect(decoder.flush().isEmpty)
    }

    @Test func decodesByteByByte() {
        var decoder = UTF8ChunkDecoder()
        let text = "Déjà vu ☕️ 🍺"
        let decoded = Array(text.utf8).map { decoder.decode(Data([$0])) }.joined() + decoder.flush()
        #expect(decoded == text)
    }

    @Test func keepsASplitThreeByteCharacter() {
        let bytes = Array("5 €".utf8)  // € is 3 bytes: E2 82 AC
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Data(bytes[0..<4])) == "5 ")
        #expect(decoder.decode(Data(bytes[4...])) == "€")
    }

    @Test func decodesStrayContinuationBytesAtOnce() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Data([0x61, 0x80, 0x80, 0x80, 0x80])) == "a\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}")
        #expect(decoder.flush().isEmpty)
    }

    @Test func handlesAnEmptyChunk() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Data()).isEmpty)
    }

    @Test func flushesAnUnfinishedCharacterAsReplacement() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Data([0xF0, 0x9F])).isEmpty)
        #expect(decoder.flush() == "\u{FFFD}")
    }
}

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

    /// While a progress line is being redrawn ("50%\r"), the panel shows its last state,
    /// not an empty line.
    @Test func showsAProgressLineWaitingForItsNextState() {
        var log = OutputLog()
        log.append("10%\r50%\r")
        #expect(log.displayLines.map(\.text) == ["50%"])
    }

    /// Windows-style line ends ("\r\n") end a line. Swift reads "\r\n" as one `Character`,
    /// so splitting on "\n" alone does not see it.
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

    /// A chunk can end right after the "\r" of a redraw: the next chunk replaces that state.
    @Test
    func aRedrawSplitAcrossChunksReplacesTheLine() {
        var log = OutputLog()
        log.append("50%\r")
        log.append("60%")
        #expect(log.displayLines.map(\.text) == ["60%"])
    }

    /// Exactly one line over the limit is already too many.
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

@Suite("CommandRunner edge cases", .timeLimit(.minutes(1)))
struct CommandRunnerEdgeCaseTests {

    @Test func throwsForAMissingExecutable() async {
        await #expect(throws: (any Error).self) {
            try await CommandRunner.run(executable: URL(fileURLWithPath: "/nonexistent/tool"), arguments: [])
        }
    }

    @Test func handlesOutputLargerThanThePipeBuffer() async throws {
        // 200 000 bytes: far more than a pipe holds (64 KB), must not deadlock.
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 200000 /dev/zero | tr '\\\\0' 'x'"]
        )
        #expect(result.standardOutput.count == 200_000)
    }

    @Test func cancellationStopsTheProcessAndThrows() async {
        let start = Date()
        let task = Task {
            try await CommandRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"])
        }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func doesNotWaitForeverOnAPipeHeldByAChild() async throws {
        // The shell exits at once but leaves a background child holding stdout.
        let start = Date()
        let result = try await CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo done; sleep 30 &"]
        )
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.hasPrefix("done"))
        #expect(Date().timeIntervalSince(start) < 10)
    }
}

@Suite("BrewClient with a fake brew", .timeLimit(.minutes(1)))
struct FakeBrewTests {

    @Test func searchWithNoMatchReturnsEmptyResults() async throws {
        let brew = try FakeBrew(#"echo 'Error: No formulae or casks found for "zzz".' >&2; exit 1"#)
        let results = try await BrewClient(executable: brew.url).search("zzz")
        #expect(results.isEmpty)
        withExtendedLifetime(brew) {}
    }

    @Test func otherFailuresAreThrownWithAHint() async throws {
        let brew = try FakeBrew("echo 'sudo: a terminal is required to read the password' >&2; exit 1")
        do {
            try await BrewClient(executable: brew.url).run(["upgrade", "--cask", "x"])
            Issue.record("expected a failure")
        } catch BrewError.commandFailed(let code, _, let hint) {
            #expect(code == 1)
            #expect(hint == .needsAdministratorPassword)
        }
        withExtendedLifetime(brew) {}
    }

    /// `brew doctor` exits with 1 when it only has warnings: the caller can accept that code.
    @Test func acceptedExitCodesAreNotFailures() async throws {
        let brew = try FakeBrew("echo 'Warning: something to look at'; exit 1")
        let result = try await BrewClient(executable: brew.url).run(["doctor"], acceptedExitCodes: [0, 1])
        #expect(result.exitCode == 1)
        #expect(result.standardOutput.contains("Warning"))
        withExtendedLifetime(brew) {}
    }
}

@MainActor
@Suite("OutputCoalescer", .timeLimit(.minutes(1)))
struct OutputCoalescerTests {

    /// Collects what the coalescer delivers, with the time of each delivery.
    private final class Deliveries {
        var texts: [String] = []
        var times: [ContinuousClock.Instant] = []
    }

    /// A chunk delivered twice would print its lines twice in the output panel.
    @Test func deliversEachChunkOnceInOrder() {
        let deliveries = Deliveries()
        let coalescer = OutputCoalescer { deliveries.texts.append($0) }

        coalescer.add("a")
        coalescer.add("b")
        coalescer.flush()
        coalescer.add("c")
        coalescer.flush()
        coalescer.flush()

        #expect(deliveries.texts == ["ab", "c"])
    }

    /// The point of the coalescer: however many chunks arrive, the UI is updated at most
    /// once per interval. A chunk added right after a delivery waits for the next interval.
    @Test func deliversAtMostOncePerInterval() async throws {
        let interval = Duration.milliseconds(100)
        let deliveries = Deliveries()
        var coalescer: OutputCoalescer?
        coalescer = OutputCoalescer(interval: interval) { text in
            deliveries.texts.append(text)
            deliveries.times.append(.now)
            if deliveries.texts.count == 1 { coalescer?.add("c") }
        }

        coalescer?.add("a")
        coalescer?.add("b")
        for _ in 0..<100 where deliveries.texts.count < 2 { try await Task.sleep(for: .milliseconds(20)) }

        #expect(deliveries.texts == ["ab", "c"])
        if deliveries.times.count == 2 {
            #expect(deliveries.times[1] - deliveries.times[0] >= interval)
        }
    }
}
