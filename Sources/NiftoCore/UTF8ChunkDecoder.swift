// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Turns the chunks read from a pipe into text without breaking characters.
///
/// A read can stop in the middle of a multi-byte character (🍺 takes 4 bytes). Such a tail is
/// set aside and put in front of the next chunk, instead of being decoded as "�".
public struct UTF8ChunkDecoder: Sendable {
    private var carry: [UInt8] = []

    public init() {}

    /// The text of `chunk`, minus a character it leaves unfinished (kept for the next call).
    public mutating func decode(_ chunk: Data) -> String {
        var bytes = carry + chunk
        let tail = Self.unfinishedTailLength(bytes)
        carry = Array(bytes.suffix(tail))
        bytes.removeLast(tail)
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Whatever is still set aside when the stream ends; an unfinished character becomes "�".
    public mutating func flush() -> String {
        let text = String(decoding: carry, as: UTF8.self)
        carry.removeAll()
        return text
    }

    /// How many bytes at the end of `bytes` belong to a character that is not complete yet.
    ///
    /// Looks at most 3 bytes back (a character is 4 bytes at most). The first byte that is not
    /// a continuation byte (`10xxxxxx`) starts the last character; its count of leading 1 bits
    /// is the character's length.
    static func unfinishedTailLength(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else { return 0 }
        for distance in 1...min(3, bytes.count) {
            let byte = bytes[bytes.count - distance]
            let leadingOnes = (~byte).leadingZeroBitCount
            if leadingOnes == 1 { continue }  // continuation byte: keep looking back
            return (2...4).contains(leadingOnes) && leadingOnes > distance ? distance : 0
        }
        return 0  // nothing found, or only continuation bytes: malformed, decode as is
    }
}
