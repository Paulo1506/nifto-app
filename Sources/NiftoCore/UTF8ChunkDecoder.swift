// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A read can stop in the middle of a character (🍺 takes 4 bytes): its first bytes wait for the next chunk.
public struct UTF8ChunkDecoder: Sendable {
    private var carry: [UInt8] = []

    public init() {}

    public mutating func decode(_ chunk: Data) -> String {
        var bytes = carry + chunk
        let tail = Self.unfinishedTailLength(bytes)
        carry = Array(bytes.suffix(tail))
        bytes.removeLast(tail)
        return String(decoding: bytes, as: UTF8.self)
    }

    public mutating func flush() -> String {
        let text = String(decoding: carry, as: UTF8.self)
        carry.removeAll()
        return text
    }

    static func unfinishedTailLength(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else { return 0 }
        for distance in 1...min(3, bytes.count) {
            let byte = bytes[bytes.count - distance]
            let leadingOnes = (~byte).leadingZeroBitCount
            if leadingOnes == 1 { continue }
            return (2...4).contains(leadingOnes) && leadingOnes > distance ? distance : 0
        }
        return 0
    }
}
