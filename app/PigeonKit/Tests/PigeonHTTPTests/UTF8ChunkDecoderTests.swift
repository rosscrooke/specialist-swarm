import Testing
@testable import PigeonHTTP

@Suite struct UTF8ChunkDecoderTests {
    @Test func holdsBackSplitTwoByteCharacter() {
        var decoder = UTF8ChunkDecoder()
        let bytes = Array("café".utf8) // é = C3 A9
        #expect(decoder.decode(bytes.dropLast()) == "caf")
        #expect(decoder.decode(bytes.suffix(1)) == "é")
        #expect(decoder.finish() == "")
    }

    @Test func byteByByteMultiByteAndEmoji() {
        var decoder = UTF8ChunkDecoder()
        let text = "Réponse 🕊️ ok\n\nfin"
        var out = ""
        for byte in text.utf8 { out += decoder.decode([byte]) }
        out += decoder.finish()
        #expect(out == text)
    }

    @Test func preservesNewlines() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode(Array("a\n".utf8)) + decoder.decode(Array("\nb".utf8)) == "a\n\nb")
    }

    @Test func truncatedCharacterAtEndBecomesReplacement() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode([0x61, 0xE2, 0x82]) == "a")
        #expect(decoder.finish() == "\u{FFFD}")
    }

    @Test func invalidBytesDoNotStallTheStream() {
        var decoder = UTF8ChunkDecoder()
        #expect(decoder.decode([0xFF, 0x62]) == "\u{FFFD}b")
        #expect(decoder.decode([0x80, 0x80, 0x80, 0x80, 0x63]).hasSuffix("c"))
    }
}
