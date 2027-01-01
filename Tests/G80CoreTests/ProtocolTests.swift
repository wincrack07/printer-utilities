import AppKit
import CryptoKit
import PrinterKit
import XCTest

@testable import G80Core

final class ProtocolTests: XCTestCase {
  func testCommands() throws {
    let c = try commands()
    let pairs: [(String, Data)] = [
      ("STATUS_MONITOR", G80.live), ("SW_DATE", G80.softwareDate),
      ("DEVICE_INFO_READING", G80.identity), ("RESTART", G80.restart),
      ("READ_PRINTINFO", G80.counters), ("READ_PRINTERSTATUS", G80.detail),
      ("CLEAN_ALL_PRINTINFO", G80.clearAll), ("CUT_TIMES", G80.cut),
      ("CLEAN_LOGOS_INPRINTER", G80.clearLogo), ("BT_LAOD", Wireless.bluetooth.read),
      ("WIFI_NAME_LOAD", Wireless.name.read), ("WIFI_PWD_LOAD", Wireless.password.read),
    ]
    for (key, data) in pairs { XCTAssertEqual(data, c[key], key) }
    XCTAssertEqual(G80.feed, Data([10, 10, 10]))
    XCTAssertEqual(G80.line, Data([10]))
    for (i, name) in zip(Interface.allCases, ["RS232", "USB", "ETHERNET"]) {
      XCTAssertEqual(i.probe, c[name + "_COMMUNICATION_TEST"])
      XCTAssertEqual(i.echo, c[name + "_COMMUNICATION_RECEIVE"])
    }
    let tests = [
      "PRINT_TEST_SHORT", "PRINT_TEST_LONG", "PRINT_EVEN_TEST", "BEEP_TEST", "OPEN_CASHBOX_TEST",
      "CMD_TEST_QRCODE", "CMD_TEST_GENERAL", "CMD_TEST_PAGEMODE", "SDRAM_TEST", "FLASH_TEST",
    ]
    for (test, key) in zip(PrinterTest.allCases, tests) { XCTAssertEqual(test.packet, c[key], key) }
    XCTAssertEqual(PrinterTest.jobs([.page, .qr, .general]), tests[5...7].map { c[$0]! })
    for (field, name) in zip(
      Counter.allCases,
      [
        "FEED_LINES", "PRINTED_LINES", "CUTPAPER_TIMES", "HEADOPEN_TIMES", "PAPEROUT_TIMES",
        "ERROR_TIMES",
      ])
    {
      XCTAssertEqual(field.clear, c["CLEAN_PRINTINFO_" + name])
    }
  }

  func testDynamic() throws {
    let e: Examples = try fixture("examples")
    var p = Parameters()
    p.ip = "192.168.1.2"
    p.gateway = "192.168.1.1"
    p.dip.baud = 2
    let packets: [String: Data] = try [
      "SetIP 192.168.1.2": p.write(.ip), "SetGateway 192.168.1.1": p.write(.gateway),
      "Serial number ABC": G80.serial("ABC", encoding: .gb18030),
      "Wi-Fi name ABC": Wireless.name.write("ABC", encoding: .gb18030),
      "Software DIP all unchecked, baud 115200": p.dip.packet(),
      "Cut beep on, duration 3, count 7": CutBeep(enabled: 1, count: 7, duration: 3).packet(),
      "One logo, w=1, h=3, black white black": G80.logos([MonoBitmap(rows: ["#", ".", "#"])]),
    ]
    XCTAssertEqual(packets.mapValues(\.hexString), e.dynamicWrites)
    XCTAssertEqual(
      try p.write(.mac, random: { 254 }).hexString, "1F 1B 1F 91 00 49 44 00 47 50 FE FE FE")
    XCTAssertEqual(p.mac, "00:47:50:FE:FE:FE")
    XCTAssertEqual(
      try Wireless.password.write("á\0", encoding: .windows1252),
      try commands()["WIFI_PWD_SET"]! + Data([0xe1]).fixedLength(16))
    XCTAssertThrowsError(
      try Wireless.password.write(String(repeating: "大", count: 9), encoding: .big5))
    XCTAssertThrowsError(try Wireless.bluetooth.write("a", encoding: .utf8))
    XCTAssertEqual(try G80.serial(String(repeating: "A", count: 40), encoding: .utf8).count, 44)
    let big5 = try G80.serial("A" + String(repeating: "大", count: 20), encoding: .big5)
    XCTAssertEqual(big5.count, 44)
    let fifteen = try PrinterTextEncoding.big5.encode(String(repeating: "大", count: 15))
    XCTAssertEqual(big5.suffix(32), Data([65]) + fifteen + Data([0]))
    for ip in ["0.1.2.3", "01.2.3.4", "256.0.0.1", "a", "1.2.3.4 "] {
      XCTAssertThrowsError(try G80.ipv4(ip))
    }
  }

  func testEditor() throws {
    var p = Parameters()
    XCTAssertEqual(p.encoding, .gb18030)
    p.indices[.language] = 1
    XCTAssertEqual(p.encoding, .big5)
    XCTAssertEqual(
      try G80.transfer("中\r\n", hex: false, encoding: p.encoding).hexString, "A4 A4 0D 0A")
    XCTAssertEqual(
      try G80.transfer("a4 A40d0A", hex: true, encoding: p.encoding).hexString, "A4 A4 0D 0A")
    for text in ["0", "a\tb", "AB\n", "gg"] {
      XCTAssertThrowsError(try G80.transfer(text, hex: true, encoding: .utf8))
    }
    XCTAssertEqual(try G80.interval("500"), .milliseconds(500))
    for n in ["", "0", "-1", "2147483648", "12s"] { XCTAssertThrowsError(try G80.interval(n)) }
  }

  func testReadRequests() throws {
    let e: Examples = try fixture("examples")
    XCTAssertEqual(Parameter.allCases.count, 28)
    for (field, read) in zip(Parameter.allCases, e.parameterReads) {
      XCTAssertEqual(field.read.hexString, read.request)
      XCTAssertEqual(field.length, read.expectBytes)
      var form = Parameters()
      XCTAssertThrowsError(try form.apply(Data(count: field.length), to: field))
      XCTAssertThrowsError(try form.apply(field.key, to: field))
    }
  }

  func testOptionWrites() throws {
    let c = try commands()
    let cases: [Parameter: [String]] = [
      .clients: ["CONNECT_CLIENT_1", "CONNECT_CLIENT_2"],
      .speed: ["ETHERNET_SPEED_SETTING_10MHZ", "ETHERNET_SPEED_SETTING_100MHZ"],
      .usb: ["USB_VCOM", "USB_UTP"], .fixed: ["USB_UNFIXED", "USB_FIXED"],
      .language: ["GB18030", "BIG5", "KOREAN", "JAPANESE", "SHIFT_JIS", "JIS"].map {
        "LANGUAGE_SETTING_" + $0
      },
      .fontB: ["FONTB_OFF", "FONTB_ON"], .custom: ["CUSTOMIZED_FONT_OFF", "CUSTOMIZED_FONT_ON"],
      .direction: ["DIRECTION_80250N", "DIRECTION_H80250N"],
      .motor: ["ACCELERATION_OF_MOTOR_OFF", "ACCELERATION_OF_MOTOR_ON"],
      .printSpeed: ["PRINT_SPEED_200", "PRINT_SPEED_250", "PRINT_SPEED_300"],
      .reprint: ["PAPEROUT_REPRINT_OFF", "PAPEROUT_REPRINT_ON"],
      .width: ["PAPER_WIDTH_58MM", "PAPER_WIDTH_80MM"],
      .headCut: ["HEADCLOSE_AUTOCUT_OFF", "HEADCLOSE_AUTOCUT_ON"],
      .offset: ["Y_OFFSET_1", "Y_OFFSET_05"],
      .macDisplay: ["MAC_SHOW_DEC", "MAC_SHOW_HEX"], .qr: ["QRCODE_OFF", "QRCODE_ON"],
      .logo: ["LOGO_PRINT_OFF", "LOGO_PRINT_ON"], .dip: ["DIP_OFF", "DIP_ON"],
    ]
    for (field, names) in cases {
      XCTAssertEqual(field.options.count, names.count)
      for (i, name) in names.enumerated() {
        XCTAssertEqual(
          try field.setting(i), c[field == .language || field == .speed ? name : name + "_SETTING"],
          name)
      }
    }
    let suffixes: [(Parameter, String, [UInt8])] = [
      (.acceleration, "ACCELERATION_OF_MOTOR_SETTING", [1, 2, 3, 4, 5]),
      (.density, "DENSITY_SETTING_HEADER", [0x16, 0x61, 1, 2, 3, 4, 5, 6, 7, 8]),
      (.dhcp, "DHCP_MODE_SETTING_HEADER", [0x11, 0x22, 0x33, 0x44]),
    ]
    for (field, header, values) in suffixes {
      for (i, value) in values.enumerated() {
        XCTAssertEqual(try field.setting(i), c[header]! + Data([value]))
      }
    }
    for i in 0...9 {
      XCTAssertEqual(
        try Parameter.disconnect.setting(i),
        c["NETWORK_AUTODICONNECTED_SETTING_HEADER"]! + Data([i == 0 ? 0x55 : 0x33, UInt8(i)]))
    }
    for field in Parameter.choices {
      XCTAssertThrowsError(try field.setting(-1))
      XCTAssertThrowsError(try field.setting(field.options.count))
    }
  }

  func testTables() throws {
    let e: Examples = try fixture("examples")
    XCTAssertEqual(CodePage.all.count, 72)
    var p = Parameters()
    for (i, page) in CodePage.all.enumerated() {
      let expected = e.codePages[i]
      XCTAssertEqual(page.id, expected.id)
      try p.apply(Parameter.page.key + Data(count: 6) + Data([page.id]), to: .page)
      XCTAssertEqual(p.indices[.page], i)
      let job = try page.printJob(encoding: .windows1252)
      if page.id == 33 {
        XCTAssertEqual(try p.write(.page).hexString, "1F 1B 1F FF 21")
        XCTAssertEqual(job.count, 392)
      } else {
        XCTAssertEqual(try p.write(.page).hexString, expected.write)
        XCTAssertEqual(job.count, expected.printSize)
        XCTAssertEqual(
          HexCodec.format(Data(SHA256.hash(data: job)), separator: "", uppercase: false),
          expected.printSHA256)
      }
    }
  }

  func testParsers() throws {
    let e: Examples = try fixture("examples")
    let data = try e.syntheticResponses.map { try HexCodec.parse($0.reply) }
    let status = try Status(data[0], detailed: true)
    XCTAssertEqual(status.faults, ["Head open", "Paper out"])
    XCTAssertEqual(status.voltage, 24)
    XCTAssertEqual(status.temperature, 42)
    XCTAssertEqual(try Status(Data(count: 9)).faults.count, 6)
    XCTAssertEqual(try Status(Data(repeating: 63, count: 9)).faults, [])
    XCTAssertEqual(
      try Counter.parse(data[1]), [.feed: 1000, .printed: 200, .cuts: 3, .opened: 4, .empty: 5])
    XCTAssertEqual(try Counter.parse(Data(repeating: 255, count: 30))[.feed], -1)
    var p = Parameters()
    try p.apply(data[2], to: .printSpeed)
    XCTAssertEqual(p.indices[.printSpeed], 1)
    try p.apply(data[3], to: .beep)
    XCTAssertEqual(try p.write(.beep).suffix(3), Data([1, 7, 3]))
    XCTAssertEqual(try CutBeep(count: 0).packet().suffix(2), Data([0, 1]))
    for byte in UInt8.min...UInt8.max { XCTAssertEqual(try DIP(byte).packet().last, byte) }
    let sn = Data([0xe1]).fixedLength(32)
    let info = try Identity(Data(count: 8) + sn + Data("_G 80     VER12345672020-01-10".utf8))
    XCTAssertEqual(info.serial.first, "á")
    XCTAssertEqual(info.serial.unicodeScalars.count, 32)
    XCTAssertEqual(info.model, "G80VER1234567：2020-01-10")
    XCTAssertEqual(try Wireless.parse(Data(count: 8) + Data([0xe1]).fixedLength(16)).first, "á")
    XCTAssertThrowsError(try Wireless.parse(Data(count: 23)))
    XCTAssertThrowsError(try Status(Data(count: 8)))
    XCTAssertThrowsError(try Counter.parse(Data(count: 29)))
    XCTAssertThrowsError(try Identity(Data(count: 69)))
  }

  func testImages() throws {
    var bitmap = MonoBitmap(width: 2, height: 9)
    bitmap[0, 0] = true
    bitmap[0, 8] = true
    bitmap[1, 7] = true
    XCTAssertEqual(
      try G80.logos([bitmap]), Data([28, 113, 1, 1, 0, 2, 0, 128, 1, 1, 0]) + Data(count: 12))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".png")
    let rep = NSBitmapImageRep(
      cgImage: GrayImage(width: 1, height: 3, pixels: [20, 240, 50]).makeCGImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    XCTAssertEqual(try G80.logo(url), MonoBitmap(rows: ["#", ".", "#"]))
    XCTAssertThrowsError(try G80.logos([]))
    XCTAssertThrowsError(try G80.logos(Array(repeating: bitmap, count: 256)))
    XCTAssertThrowsError(try G80.logos([MonoBitmap(width: 641, height: 1)]))
    for scale in 0...3 {
      XCTAssertEqual(try G80.printLogo("12", scale: scale), Data([28, 112, 12, UInt8(scale)]))
    }
  }
}

extension ProtocolTests {
  func testTextFiles() throws {
    let text = "México\r\n中"
    for encoding in [String.Encoding.utf8, .utf16, .utf32] {
      XCTAssertEqual(try G80.textFile(text.data(using: encoding)!), text)
    }
    XCTAssertEqual(try G80.textFile(Data([239, 187, 191, 65])), "A")
    XCTAssertThrowsError(try G80.textFile(Data([255])))
  }

  func testReadChoices() throws {
    var form = Parameters()
    for field in Parameter.choices {
      for i in field.options.indices {
        let value: [UInt8]
        switch field {
        case .clients, .language, .density: value = [UInt8(i + 1)]
        case .page: value = [CodePage.all[i].id]
        case .acceleration: value = [[10, 8, 6, 4, 2][i]]
        case .printSpeed: value = [[0, 200], [0, 250], [1, 44]][i]
        default: value = [UInt8(i)]
        }
        try form.apply(Data(count: 5) + field.key + Data([0]) + Data(value), to: field)
        XCTAssertEqual(form.indices[field], i)
      }
    }
    XCTAssertThrowsError(try form.apply(Data(count: 8) + Parameter.printSpeed.key, to: .printSpeed))
    XCTAssertThrowsError(
      try form.apply(Parameter.page.key + Data(count: 6) + Data([254]), to: .page))
    for (i, rate) in [19200, 9600, 115200, 38400].enumerated() {
      XCTAssertEqual(DIP.bauds[i], rate)
      var dip = DIP()
      dip.baud = i
      XCTAssertEqual(try dip.packet().last, [255, 191, 127, 63][i])
    }
  }

  func testCatalog() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Apps/PrinterUtilities/Localizable.xcstrings")
    let catalog = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    for key in [
      "Data Transfer", "Parameter Setting", "NV Logo", "Printer Statistics", "Firmware Upgrade",
      "Advanced",
    ] {
      XCTAssertNotNil(strings[key])
    }
    for (key, entry) in strings {
      let translations = try XCTUnwrap(
        entry["localizations"] as? [String: [String: [String: String]]])
      for language in ["es", "en"] {
        XCTAssertFalse(try XCTUnwrap(translations[language]?["stringUnit"]?["value"], key).isEmpty)
      }
    }
  }
}
