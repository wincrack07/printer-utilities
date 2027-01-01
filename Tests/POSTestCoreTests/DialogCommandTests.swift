import XCTest
import PrinterKit
@testable import POSTestCore

/// Spec-asserted bytes of the Advanced dialog and its sub-dialogs.
final class DialogCommandTests: XCTestCase {
    // Rows 52–71 without captures: limits and option tables.
    func testAdvancedRangesAndTables() throws {
        XCTAssertThrowsError(try POSCommand.setDelta(16))
        XCTAssertThrowsError(try POSCommand.p76Density(3))
        XCTAssertThrowsError(try POSCommand.paperWidth(index: 8))
        XCTAssertThrowsError(try POSCommand.density(level: 0))
        XCTAssertThrowsError(try POSCommand.alarm(mode: 0, takeTimeout: 70000, alarmTimeout: 1))
        XCTAssertEqual(POSOptions.paperWidths.count, 8)
        XCTAssertEqual(POSOptions.p76Densities, ["LIGHT", "NORMAL", "DARK"])
        XCTAssertEqual(POSOptions.printerBaudRates, [9600, 19200, 38400, 115200])
        XCTAssertEqual(POSOptions.baudRates, [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 128000])
        XCTAssertEqual(POSOptions.wifiKeyTypes.count, 10)
        XCTAssertEqual(POSOptions.wifiKeyTypes[POSOptions.defaultWifiKeyType], "WPA2_AES_PSK")
        XCTAssertEqual(POSOptions.rasterWidths.map(\.dots), [384, 512, 576, 640])
    }

    // Row 56: printer code page list and command.
    func testPrinterCodePages() throws {
        XCTAssertEqual(PrinterCodePage.all.first?.title, "0:PC437(Europe)")
        XCTAssertEqual(PrinterCodePage.all.last?.number, 255)
        XCTAssertEqual(PrinterCodePage.all.count, 69)
        XCTAssertEqual(Set(PrinterCodePage.all.map(\.number)).count, 69)
        let page = try XCTUnwrap(PrinterCodePage.all.first { $0.number == 16 })
        XCTAssertEqual(POSCommand.setPrinterCodePage(page).hexString, "1F 1B 1F FF 10 0A 00")
    }

    // Row 72: InputBox Windows code pages.
    func testWindowsCodePages() {
        XCTAssertEqual(WindowsCodePage.all.first?.number, 37)
        XCTAssertEqual(WindowsCodePage.all.last?.number, 65006)
        XCTAssertEqual(WindowsCodePage.all.count, 139)
        let supported = WindowsCodePage.supported.map(\.number)
        for cp in [437, 850, 936, 950, 1252, 65001] { XCTAssertTrue(supported.contains(cp), "\(cp)") }
    }

    // Row 58: barcode test, height is the displayed value. Every symbology's bytes were rebuilt
    // from the stack writes of @4075b0 and the strings at 0x581560…0x58163f of the original
    // binary (hh = height byte), not from the builder.
    func testBarcodeTest() throws {
        let head = "1B 40 1B 61 01 1D 48 00 1D 77 "
        let expected: [BarcodeSymbology: String] = [
            .upcA: "03 1D 68 hh 1D 6B 41 0B 30 31 32 33 34 35 36 37 38 39 30 "
                + "55 50 43 5F 41 20 30 31 32 33 34 35 36 37 38 39 30 35 0A 0A 1B 40 00",
            .upcE: "03 1D 68 hh 1D 6B 42 0B 30 31 32 33 34 35 36 37 38 39 30 "
                + "55 50 43 5F 45 20 30 31 32 33 34 35 30 35 0A 0A 1B 40 00",
            .ean13: "03 1D 68 hh 1D 6B 43 0C 30 31 32 33 34 35 36 37 38 39 30 31 "
                + "45 41 4E 28 4A 41 4E 29 31 33 20 30 31 32 33 34 35 36 37 38 39 30 31 0A 0A 1B 40 00",
            .ean8: "03 1D 68 hh 1D 6B 44 07 30 31 32 33 34 35 36 "
                + "45 41 4E 28 4A 41 4E 29 38 20 30 31 32 33 34 35 36 0A 0A 1B 40 00",
            .code39: "03 1D 68 hh 1D 6B 45 07 30 31 32 33 34 35 36 "
                + "43 4F 44 45 33 39 20 30 31 32 33 34 35 36 0A 0A 1B 40 00",
            .itf: "03 1D 68 hh 1D 6B 46 0A 30 31 32 33 34 35 36 37 38 39 "
                + "49 54 46 20 30 31 32 33 34 35 36 37 38 39 0A 0A 1B 40 00",
            .codabar: "02 1D 68 hh 1D 6B 47 0C 42 31 32 33 34 35 36 37 38 39 30 42 "
                + "43 4F 44 41 42 41 52 20 30 31 32 33 34 35 36 37 38 39 0A 0A 1B 40 00",
            .code93: "03 1D 68 hh 1D 6B 48 0A 30 31 32 33 34 35 36 37 38 39 "
                + "43 4F 44 45 39 33 20 30 31 32 33 34 35 36 37 38 39 0A 0A 1B 40 00",
            .code128: "03 1D 68 hh 1D 6B 49 0A 7B 42 30 31 32 33 34 35 36 37 "
                + "43 4F 44 45 31 32 38 20 30 31 32 33 34 35 36 37 0A 0A 1B 40 00",
        ]
        // Send lengths of @4075b0: 0x34, 0x30, 0x3A, 0x2F, 0x2C, 0x2F, 0x35, 0x32, 0x31.
        let lengths: [BarcodeSymbology: Int] = [.upcA: 52, .upcE: 48, .ean13: 58, .ean8: 47, .code39: 44, .itf: 47,
                                                 .codabar: 53, .code93: 50, .code128: 49]
        XCTAssertEqual(Set(expected.keys), Set(BarcodeSymbology.allCases))
        for symbology in BarcodeSymbology.allCases {
            for height in [1, 50, 129, 255] {
                let data = try POSCommand.barcodeTest(symbology, height: height)
                let hex = head + expected[symbology]!.replacingOccurrences(of: "hh", with: String(format: "%02X", height))
                XCTAssertEqual(data.hexString, hex, "\(symbology.title) height \(height)")
                XCTAssertEqual(data.count, lengths[symbology], symbology.title)
            }
        }
        XCTAssertThrowsError(try POSCommand.barcodeTest(.itf, height: 0))
        XCTAssertThrowsError(try POSCommand.barcodeTest(.itf, height: 256))
    }

    // Rows 145–148: paper saving.
    func testPaperSaving() throws {
        XCTAssertEqual(try POSCommand.paperSaving(.topBlank, index: 1).hexString, "1F 1B 1F 00 0A 00 01")
        XCTAssertEqual(try POSCommand.paperSaving(.middleBlank, index: 1).hexString, "1F 1B 1F 00 0A 01 19")
        XCTAssertEqual(try POSCommand.paperSaving(.lineSpacing, index: 2).hexString, "1F 1B 1F 00 0A 02 32")
        XCTAssertEqual(try POSCommand.paperSaving(.barcodeHeight, index: 3).hexString, "1F 1B 1F 00 0A 03 4B")
        XCTAssertThrowsError(try POSCommand.paperSaving(.topBlank, index: 2))
    }

    // Rows 119–124: 2D barcode.
    func testQRCommands() throws {
        var qr = QRTest()
        qr.text = "AB"
        qr.eccIndex = 2
        qr.scale = 7
        XCTAssertEqual(try qr.commands(encoding: .gbk).map(\.hexString), [
            "1B 40 0A 1D 28 6B 30 67 07", "1D 28 6B 30 69 50", "1D 28 6B 30 80 03 00 41 42 00", "1D 28 6B 30 81 1B 4A C8",
        ])
        for (index, byte) in ["48", "49", "50", "51"].enumerated() {
            qr.eccIndex = index
            XCTAssertEqual(try qr.commands(encoding: .gbk)[1].hexString, "1D 28 6B 30 69 " + byte)
        }
        qr.cut = true
        XCTAssertEqual(try qr.commands(encoding: .gbk)[3].hexString, "1D 28 6B 30 81 1B 4A FA 1D 56 01")
        qr.text = "中"
        XCTAssertEqual(try qr.commands(encoding: .gbk)[2].hexString, "1D 28 6B 30 80 03 00 D6 D0 00")
        qr.text = ""
        XCTAssertThrowsError(try qr.commands(encoding: .gbk)) { XCTAssertEqual($0 as? POSError, .emptyInput) }
        let preview = try QRTest().preview(encoding: .gbk)
        XCTAssertGreaterThan(preview.width, 21 * 7)
        XCTAssertEqual(preview.width, preview.height)
    }

    // Rows 149–150: queuing ticket. Expected bytes are read from @415860 and the 32-byte
    // template at 0x588b90 of the original binary, not from the builder.
    func testQueuingTicket() throws {
        let template = "0A 0A 1D 21 66 40 63 6E 74 1B 4A FF 0A 1D 21 00 1B 21 20 40 64 61 74 65 1B 4A FF 1B 4A 30 1D 56 "
            + "00 40 65 6E 64 00 00 00 00"
        var ticket = QueuingTicket()
        ticket.initialValue = 1
        ticket.copies = 2
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 31
        let calendar = Calendar(identifier: .gregorian)
        ticket.date = calendar.date(from: parts)!
        let data = try ticket.setCommand(encoding: .gbk, calendar: calendar)
        XCTAssertEqual(data.hexString, "1F 1B 1F 84 01 01 00 00 01 26 12 31 00 1F 1B 1F 84 05 02 1F 1B 1F 84 02 "
            + "1B 40 1B 21 08 1B 61 01 "
            + "50 4C 45 41 53 45 20 57 41 49 54 20 46 4F 52 20 59 4F 55 52 20 53 45 52 56 49 43 45 20 53 4F 4F 4E "
            + template)
        XCTAssertEqual(data.count, 73 + 33)

        ticket.initialValue = 0x101
        ticket.copies = 1
        ticket.text = "中"
        parts.year = 2000; parts.month = 1; parts.day = 9
        ticket.date = calendar.date(from: parts)!
        XCTAssertEqual(try ticket.setCommand(encoding: .gbk, calendar: calendar).hexString,
                       "1F 1B 1F 84 01 01 00 01 01 00 01 09 00 1F 1B 1F 84 05 01 1F 1B 1F 84 02 "
                       + "1B 40 1B 21 08 1B 61 01 D6 D0 " + template)

        XCTAssertEqual(QueuingTicket.offCommand.hexString, "1F 1B 1F 84 01 00 00 00 01 15 11 19 00")
        ticket.initialValue = 0
        XCTAssertThrowsError(try ticket.setCommand(encoding: .gbk))
    }

    // Rows 128–135, 159: Net settings.
    func testNetSettings() throws {
        var net = NetSettings()
        XCTAssertEqual(try net.setIPCommand().hexString, "1F 1B 1F 22 C0 A8 7B 64")
        XCTAssertEqual(try net.setMaskCommand().hexString, "1F 1B 1F B0 FF FF FF 00")
        XCTAssertEqual(try net.setGatewayCommand().hexString, "1F 1B 1F B1 C0 A8 7B 01")
        XCTAssertEqual(try net.setAddressCommand().hexString, "1F 1B 1F B2 C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01")
        net.ssid = "AB"
        net.key = "12"
        XCTAssertEqual(try net.wifiCommand(encoding: .gbk).hexString, "1F 1B 1F B3 06 41 42 00 31 32 00")
        XCTAssertEqual(try net.setAllCommand(encoding: .gbk).hexString,
                       "1F 1B 1F B4 C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01 06 41 42 00 31 32 00")
        net.command = "AT+SIP=0"
        XCTAssertEqual(try net.commandSetCommand(encoding: .gbk),
                       Data([0x1F, 0x1B, 0x1F, 0x00, 0x00, 0x01, 0xAA, 0x22]) + Data("AT+SIP=0".utf8) + Data([0x22]))
        net.command = "AT"
        XCTAssertThrowsError(try net.commandSetCommand(encoding: .gbk)) { XCTAssertEqual($0 as? POSError, .commandTooShort) }
        net.ip = "1.2.3"
        XCTAssertThrowsError(try net.setIPCommand())
    }

    // Row 136: Bluetooth.
    func testBluetooth() throws {
        var bt = BluetoothSettings()
        let head = "1F 1B 1F 62 74 73 0D 0A " + Data("AT+NAME".utf8).hexString
        XCTAssertEqual(try bt.command(encoding: .gbk).hexString,
                       head + " " + Data("Printer001".utf8).hexString + " 0D 0A " + Data("AT+PIN123456".utf8).hexString
                       + " 0D 0A 0D 0A 00 00")
        bt.setName = false
        bt.setPin = false
        bt.sendUserCommand = true
        bt.userCommand = "AT+X"
        XCTAssertEqual(try bt.command(encoding: .gbk).hexString,
                       head + " " + Data("AT+X".utf8).hexString + " 0D 0A 0D 0A 00 00")
        bt.sendUserCommand = false
        XCTAssertEqual(try bt.command(encoding: .gbk).hexString, head + " 0D 0A 0D 0A 00 00")
    }

    // Rows 89–92, 75: P76 black mark values from the 76BM capture lines of emu_blackmark.txt,
    // without the original's high-byte carry (see EmulatedCaptureTests.testBlackMark76Captures).
    func testBlackMarkUnits() throws {
        var bm = BlackMark()
        bm.cutOffset = 20
        bm.printStart = 20
        XCTAssertEqual(try bm.cutOffsetUnits(), 160)
        bm.units = .p76
        XCTAssertEqual(try bm.cutOffsetUnits(), 0x8E)
        XCTAssertEqual(try bm.printStartUnits(), 0xE3)
        XCTAssertEqual(try bm.printStartCommand().hexString, "1D 28 46 04 00 01 00 E3 00 00")
        bm.cutOffset = 60
        bm.printStart = 30
        XCTAssertEqual(try bm.cutOffsetUnits(), 0x0653)
        XCTAssertEqual(try bm.cutOffsetCommand().hexString, "1D 28 46 04 00 02 00 53 06 00")
        // The original adds the cut offset's high byte (06) to this command's high byte and sends 1C 07.
        XCTAssertEqual(try bm.printStartCommand().hexString, "1D 28 46 04 00 01 00 1C 01 00")
        bm.maxLength = 49
        XCTAssertThrowsError(try bm.maxLengthCommand())
        bm.maxWidth = 31
        XCTAssertThrowsError(try bm.maxWidthCommand())
        bm.cutOffset = 1001
        XCTAssertThrowsError(try bm.cutOffsetCommand())
    }
}
