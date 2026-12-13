// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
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
