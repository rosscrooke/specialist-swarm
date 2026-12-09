/// Decodes a UTF-8 byte stream that arrives in arbitrary chunks. A multi-byte character split
/// across two chunks is held back until its last byte arrives. Invalid bytes become U+FFFD.
struct UTF8ChunkDecoder: Sendable {
    private var pending: [UInt8] = []

    init() {}

    /// Text for every complete character received so far (possibly empty).
    mutating func decode<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        pending.append(contentsOf: bytes)
        let cut = Self.completePrefixLength(pending)
        guard cut > 0 else { return "" }
        let text = String(decoding: pending[0..<cut], as: UTF8.self)
        pending.removeFirst(cut)
        return text
    }

    /// Flushes what is left at end of stream (an incomplete character becomes U+FFFD).
    mutating func finish() -> String {
        defer { pending.removeAll() }
        return pending.isEmpty ? "" : String(decoding: pending, as: UTF8.self)
    }

    /// Length of the longest prefix that does not end inside an incomplete character.
    static func completePrefixLength(_ bytes: [UInt8]) -> Int {
        let n = bytes.count
        // Walk back over at most 3 continuation bytes (10xxxxxx) to the last lead byte.
        var start = n - 1
        while start >= 0, n - start <= 4, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        guard start >= 0, n - start <= 4 else { return n }
        let lead = bytes[start]
        let expected: Int
        switch lead {
        case 0x00...0x7F: expected = 1
        case 0xC0...0xDF: expected = 2
        case 0xE0...0xEF: expected = 3
        case 0xF0...0xF7: expected = 4
        default: return n // invalid lead byte: let the decoder replace it
        }
        return n - start < expected ? start : n
    }
}
