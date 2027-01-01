import XCTest
import PrinterKit
@testable import POSTestCore

/// Checklist rows 9, 10, 14, 15, 27–29, 31, 32 (main window commands, spec §2.2–2.3).
final class MainCommandTests: XCTestCase {
    func testMainWindowCommands() throws {
        XCTAssertEqual(POSCommand.cutPaper.hexString, "1D 56 42 00 0A 0A 00")
        XCTAssertEqual(POSCommand.openCashDrawer.hexString, "1B 70 00 1E FF 00")
        XCTAssertEqual(POSCommand.selfTest.hexString, "1F 1B 1F 67 00")
        XCTAssertEqual(POSCommand.restoreFactory.hexString, "1F 1B 1F 11 11 00")
        XCTAssertEqual(POSCommand.autoSendCut.hexString, "1D 56 01 0A 0A")
    }

    func testDHCP() {
        XCTAssertEqual(POSCommand.dhcp(enabled: true).hexString,
                       "1F 1B 1F 91 00 49 FA 01 5A C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01")
        XCTAssertEqual(POSCommand.dhcp(enabled: false).hexString,
                       "1F 1B 1F 91 00 49 FA 00 5A C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01")
    }

    func testSetIPAndNewID() throws {
        let ip = try IPv4Octets.parse("192.168.1.87")
        XCTAssertEqual(POSCommand.setIPOverPort(ip).hexString, "1F 1B 1F 91 00 49 50 C0 A8 01 57")
        XCTAssertEqual(POSCommand.setIP(ip).hexString, "1F 1B 1F 22 C0 A8 01 57")
        let id = IPv4Octets(1, 2, 3, 4)
        XCTAssertEqual(POSCommand.newIDOverAdmin(id).hexString, "1F 1B 1F 33 01 02 03 04 00")
        XCTAssertEqual(POSCommand.newIDOverPort(id).hexString, "1F 1B 1F 91 00 49 44 00 77 01 02 03 04")
    }

    func testIPv4Parsing() {
        XCTAssertEqual(IPv4Octets("192.0.2.222")?.octets, [192, 0, 2, 222])
        for bad in ["", "1.2.3", "1.2.3.4.5", "256.1.1.1", "a.b.c.d", "1..2.3", "1.2.3.-4"] {
            XCTAssertNil(IPv4Octets(bad), bad)
        }
        XCTAssertThrowsError(try IPv4Octets.parse("x")) { XCTAssertEqual($0 as? POSError, .invalidAddress("x")) }
        XCTAssertTrue(IPv4Octets(192, 168, 1, 5).sharesSubnet24(with: IPv4Octets(192, 168, 1, 200)))
        XCTAssertFalse(IPv4Octets(192, 168, 2, 5).sharesSubnet24(with: IPv4Octets(192, 168, 1, 200)))
    }

    func testTraditionalSamplesEndWithMainCut() throws {
        for model in PrinterModel.allCases {
            let sends = try POSCommand.traditional(model)
            XCTAssertEqual(sends.count, 2)
            XCTAssertEqual(sends[1], POSCommand.cutPaper)
            XCTAssertEqual(sends[0].prefix(2), Data([0x1B, 0x40]))
            XCTAssertTrue(sends[0].contains(Data([0x1D, 0x56, 0x20, 0x1B, 0x40])), model.title)
            XCTAssertTrue(sends[0].contains(try PrinterTextEncoding.big5.encode("範例文具店")), model.title)
            XCTAssertTrue(sends[0].contains(try PrinterTextEncoding.big5.encode("繁體中文列印測試")), model.title)
            XCTAssertTrue(sends[0].contains(Data("POS-\(model.title.suffix(2))".utf8)), model.title)
        }
        XCTAssertTrue(try POSSamples.traditional(.pos58).contains(Data("48 mm".utf8)))
        XCTAssertTrue(try POSSamples.traditional(.pos76).contains(Data("76 mm".utf8)))
        XCTAssertTrue(try POSSamples.traditional(.pos80).contains(Data("72 mm".utf8)))
    }

    func testBundledSamples() throws {
        XCTAssertEqual(POSSamples.textSamples.map(\.name), ["Characters", "Chinese"])
        XCTAssertEqual(POSSamples.logoSamples.map(\.name), ["Logo", "Pattern"])
        let characters = try String(contentsOf: POSSamples.textSamples[0].url, encoding: .utf8)
        XCTAssertTrue(characters.contains("¿Añadió el pingüino azúcar al café? ¡Sí!"))
        XCTAssertTrue(characters.contains("Für Jürgen: süße Äpfel aus dem Großmarkt."))
        // Every accented letter and symbol exists in Windows-1252; CP850 lacks œ.
        XCTAssertTrue(try XCTUnwrap(PrinterTextEncoding.windowsCodePage(1252)).canEncode(characters))
        XCTAssertFalse(try XCTUnwrap(PrinterTextEncoding.windowsCodePage(850)).canEncode(characters))
        let chinese = try String(contentsOf: POSSamples.textSamples[1].url, encoding: .utf8)
        XCTAssertTrue(chinese.contains("中文打印测试"))
        XCTAssertTrue(PrinterTextEncoding.gbk.canEncode(chinese))
    }
}
