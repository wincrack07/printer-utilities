import XCTest
import PrinterKit

/// Code pages 1200 and 65005 are little-endian and must not repeat a byte-order mark on every write.
final class UnicodeCodePageTests: XCTestCase {
    func testLittleEndianWithoutBOM() throws {
        let utf16 = try XCTUnwrap(PrinterTextEncoding.windowsCodePage(1200))
        let utf32 = try XCTUnwrap(PrinterTextEncoding.windowsCodePage(65005))
        XCTAssertEqual(try utf16.encode("Ab€", unmappable: .fail), Data([0x41, 0x00, 0x62, 0x00, 0xAC, 0x20]))
        XCTAssertEqual(try utf32.encode("A€", unmappable: .fail), Data([0x41, 0, 0, 0, 0xAC, 0x20, 0, 0]))
        XCTAssertEqual(try utf16.encode("😀", unmappable: .fail), Data([0x3D, 0xD8, 0x00, 0xDE]))
        XCTAssertEqual(utf16.decode(Data([0x41, 0x00, 0x62, 0x00])), "Ab")
        XCTAssertEqual(utf32.decode(Data([0x41, 0, 0, 0])), "A")
    }

    func testBigEndianVariantsUnchanged() throws {
        XCTAssertEqual(try PrinterTextEncoding.windowsCodePage(1201)?.encode("A"), Data([0x00, 0x41]))
        XCTAssertEqual(try PrinterTextEncoding.windowsCodePage(65006)?.encode("A"), Data([0, 0, 0, 0x41]))
    }
}
