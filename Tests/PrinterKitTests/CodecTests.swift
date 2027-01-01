import XCTest
import PrinterKit
import ImageIO
import UniformTypeIdentifiers

final class CodecTests: XCTestCase {
    func testHex() throws {
        XCTAssertEqual(try HexCodec.parse(" A \r\n0X1B,40h-FF:11\t02"), Data([10,27,64,255,17,2]))
        XCTAssertEqual(try HexCodec.parse("1 b 4 0", mode: .strictG80), ESCPOS.initialize)
        for invalid in ["A","1b\n40","1B\t40","0x11","11-22","Ｇ0"] {
            XCTAssertThrowsError(try HexCodec.parse(invalid, mode: .strictG80))
        }
        XCTAssertEqual(HexCodec.format(Data([1,254,12]), separator: "", uppercase: false, bytesPerLine: 2), "01fe\n0c")
        XCTAssertEqual(HexCodec.dump(Data([65,0]), bytesPerLine: 2), "00000000  41 00  A.")
        XCTAssertEqual(HexCodec.dump(Data([1]), bytesPerLine: 0), "")
    }

    func testCodePages() throws {
        for cp in [437,850,852,858,860,863,865,866,874,932,936,949,950,20936,51949,54936] + Array(1250...1258) {
            let enc = try XCTUnwrap(PrinterTextEncoding.windowsCodePage(cp))
            XCTAssertEqual(try enc.encode("A"), Data([65]))
        }
        let samples: [(PrinterTextEncoding,String,String)] = [
            (.cp437,"é","82"),(.cp850,"ı","D5"),(.cp858,"€","D5"),(.windows1252,"€","80"),
            (.gb2312,"中","D6 D0"),(.gb18030,"中","D6 D0"),(.gbk,"中","D6 D0"),(.big5,"中","A4 A4"),
            (.shiftJIS,"日","93 FA"),(.korean,"한","C7 D1"),(.eucKR,"한","C7 D1")
        ]
        for (enc, input, hex) in samples {
            let encoded = try enc.encode(input, unmappable: .fail)
            XCTAssertEqual(encoded.hexString, hex)
            XCTAssertEqual(enc.decode(encoded), input)
        }
        XCTAssertNil(PrinterTextEncoding.windowsCodePage(-1))
        XCTAssertFalse(PrinterTextEncoding.cp858.canEncode("ı"))
    }

    func testLossAndLines() throws {
        let enc = PrinterTextEncoding.cp437
        XCTAssertEqual(try enc.encode("A😀B", unmappable: .replace(33)), Data([65,33,66]))
        XCTAssertEqual(try enc.encode("A😀B", unmappable: .skip), Data([65,66]))
        XCTAssertThrowsError(try enc.encode("A😀B", unmappable: .fail))
        XCTAssertEqual(try enc.encode("a\r\nb\rc\n", lineEnding: .lf), Data("a\nb\nc\n".utf8))
        XCTAssertEqual(try enc.encode("a\r\nb\rc\n", lineEnding: .crlf), Data("a\r\nb\r\nc\r\n".utf8))
        XCTAssertEqual(try enc.encode("ABC", fixedLength: 2), Data([65,66]))
    }

    func testIni() throws {
        let text = "; header\r\n[QR]\r\nScale = 2\r\nUnknown=á\r\n\r\n[NET]\r\nFoo=0x20\r\n"
        let bytes = try PrinterTextEncoding.windows1252.encode(text)
        var ini = IniFile(data: bytes)
        XCTAssertEqual(try ini.data(encoding: .windows1252), bytes)
        XCTAssertEqual(ini.int("foo", in: "net"), 32)
        ini["qr", "scale"] = "4"
        XCTAssertEqual(ini.text, text.replacingOccurrences(of: "Scale = 2", with: "Scale=4"))
        ini.setInt(3, for: "Mode", in: "QR")
        XCTAssertEqual(ini.keys(in: "QR"), ["Scale","Unknown","Mode"])
        ini.removeSection("NET")
        XCTAssertEqual(ini.sections, ["QR"])
        XCTAssertEqual(IniFile(text: "[A]\nx=1").text, "[A]\nx=1")
        XCTAssertEqual(IniFile(data: try XCTUnwrap(text.data(using: .utf16))).text, text)
    }

    func testBitmap() throws {
        let bitmap = MonoBitmap(rows: ["#.......#", ".#......#", "#........"])
        XCTAssertEqual(bitmap.rasterData(), Data([128,128,64,128,128,0]))
        XCTAssertEqual(bitmap.columnData(bandTop: 0, dotsPerColumn: 8), Data([160,64,0,0,0,0,0,0,192]))
        XCTAssertEqual(bitmap.columnData(bandTop: 0, dotsPerColumn: 24).prefix(6), Data([160,0,0,64,0,0]))
        XCTAssertEqual(bitmap.inverted().inverted(), bitmap)
        XCTAssertEqual(bitmap.rows(1..<2).scaled(by: 2).width, 18)
        let gray = GrayImage(width: 4, height: 1, pixels: [0,50,190,255])
        // Lower mean is (0+50)/2 and upper mean excludes the maximum, 255.
        XCTAssertEqual(gray.g80Threshold(), 107)
        XCTAssertEqual(gray.monochrome(.iterativeG80).rasterData(), Data([192]))
        let mid = GrayImage(width: 4, height: 1, pixels: [128,128,128,128])
        XCTAssertEqual(mid.monochrome(.floydSteinberg(128)).rasterData(), Data([80]))
        XCTAssertEqual(try gray.resized(toWidth: 8).height, 2)
    }

    func testImageIO() throws {
        let bitmap = MonoBitmap(rows: ["##",".."]).scaled(by: 8)
        for type in [UTType.png, .jpeg, .bmp] {
            let bytes = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, try XCTUnwrap(bitmap.makeCGImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            let gray = try GrayImage.load(data: bytes as Data, conversion: .average)
            XCTAssertEqual(gray.monochrome(), bitmap)
        }
    }

    func testQR() throws {
        for level in QRCodeImage.ErrorCorrection.allCases {
            let bitmap = try QRCodeImage.make("A", errorCorrection: level, moduleScale: 2)
            XCTAssertEqual(bitmap.width, (21 + 8) * 2)
            XCTAssertTrue(bitmap[8,8])
            XCTAssertFalse(bitmap[7,8])
        }
        XCTAssertThrowsError(try QRCodeImage.make("", moduleScale: 0))
    }
}
