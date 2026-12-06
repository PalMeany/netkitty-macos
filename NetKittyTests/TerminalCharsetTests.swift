import XCTest

@testable import NetKittyLogic

final class TerminalCharsetTests: XCTestCase {
    func testUTF8AndUnknownNamesNeedNoCodec() {
        XCTAssertNil(TerminalTextCodec(charset: nil))
        XCTAssertNil(TerminalTextCodec(charset: "UTF-8"))
        XCTAssertNil(TerminalTextCodec(charset: "utf8"))
        XCTAssertNil(TerminalTextCodec(charset: "Shift_JIS"), "not offered here: UTF-8 is used")
    }

    func testEveryOfferedCharsetBuildsAndKeepsASCII() {
        for option in TerminalCharset.options where option.id != TerminalCharset.utf8 {
            guard var codec = TerminalTextCodec(charset: option.id) else {
                XCTFail("\(option.id) does not build")
                continue
            }
            let ascii = Array("ls -la\r\u{1B}[31mred\u{1B}[0m\u{7F}\u{08}".utf8)
            XCTAssertEqual(codec.decode(ascii), ascii, option.id)
            XCTAssertEqual(codec.encode(ascii), ascii, option.id)
        }
    }

    func testStoredNamesAreMatchedLoosely() {
        XCTAssertEqual(TerminalCharset.option(named: "koi8r")?.id, "KOI8-R")
        XCTAssertEqual(TerminalCharset.option(named: "cp1251")?.id, "Windows-1251")
        XCTAssertEqual(TerminalCharset.option(named: "windows-1251")?.id, "Windows-1251")
        XCTAssertEqual(TerminalCharset.option(named: "latin1")?.id, "ISO-8859-1")
        XCTAssertEqual(TerminalCharset.option(named: nil)?.id, "UTF-8")
        XCTAssertNil(TerminalCharset.option(named: "EBCDIC"))
        XCTAssertNil(TerminalCharset.stored("UTF-8"))
        XCTAssertEqual(TerminalCharset.stored("KOI8-R"), "KOI8-R")
        XCTAssertEqual(TerminalCharset.title(for: "EBCDIC"), "EBCDIC (not known here, UTF-8 is used)")
    }

    func testKOI8RDecodesAndEncodesRussian() {
        var codec = TerminalTextCodec(charset: "KOI8-R")!
        // "Привет" in KOI8-R.
        let koi: [UInt8] = [0xF0, 0xD2, 0xC9, 0xD7, 0xC5, 0xD4]
        XCTAssertEqual(String(decoding: codec.decode(koi), as: UTF8.self), "Привет")
        XCTAssertEqual(codec.encode(Array("Привет".utf8)), koi)
    }

    func testWindows1251AndLatin1() {
        var cyrillic = TerminalTextCodec(charset: "Windows-1251")!
        XCTAssertEqual(String(decoding: cyrillic.decode([0xCF, 0xF0, 0xE8]), as: UTF8.self), "При")
        XCTAssertEqual(cyrillic.encode(Array("Ёж".utf8)), [0xA8, 0xE6])
        var latin = TerminalTextCodec(charset: "ISO-8859-1")!
        XCTAssertEqual(String(decoding: latin.decode([0x63, 0x61, 0x66, 0xE9]), as: UTF8.self), "café")
        XCTAssertEqual(latin.encode(Array("ÿ".utf8)), [0xFF])
    }

    func testOutputSplitAnywhereDecodesTheSame() {
        let codec = TerminalTextCodec(charset: "KOI8-R")!
        let koi: [UInt8] = [0xF0, 0xD2, 0x20, 0xC9]
        let whole = codec.decode(koi)
        let split = codec.decode(Array(koi[..<1])) + codec.decode(Array(koi[1...]))
        XCTAssertEqual(whole, split)
    }

    func testACharacterSplitAcrossTwoSendsIsFinishedInTheSecond() {
        var codec = TerminalTextCodec(charset: "KOI8-R")!
        let utf8 = Array("ж".utf8)
        XCTAssertEqual(utf8.count, 2)
        XCTAssertEqual(codec.encode([utf8[0]]), [], "half a character waits")
        XCTAssertEqual(codec.encode([utf8[1], 0x61]), [0xD6, 0x61])
    }

    func testWhatTheCharsetCannotWriteIsSentAsAQuestionMark() {
        var codec = TerminalTextCodec(charset: "KOI8-R")!
        XCTAssertEqual(codec.encode(Array("a€😀b".utf8)), [0x61, 0x3F, 0x3F, 0x62])
        // A stray continuation byte and a lead with no continuation.
        XCTAssertEqual(codec.encode([0x80, 0x61]), [0x3F, 0x61])
        XCTAssertEqual(codec.encode([0xD0, 0x61]), [0x3F, 0x61])
    }
}
