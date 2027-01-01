import Foundation
import IOKit
import XCTest

@testable import G80Core
@testable import PrinterKit

/// GD32 IAP bootloader behind the real HIDTransport, HIDChannel and HIDInbox.
/// It answers under `replyID` with the ID byte leading, as IOKit delivers it.
private final class Bootloader: @unchecked Sendable {
  let inbox = HIDInbox(64)
  let replyID: UInt32
  var eraseAck: UInt8 = 1
  private let lock = NSLock()
  private var reports: [Data] = []
  private var expected = 0
  private var received = 0

  init(replyID: UInt32) { self.replyID = replyID }

  var outputs: [Data] { lock.withLock { reports } }

  private func answer(_ payload: [UInt8]) {
    let report = (replyID == 0 ? Data() : Data([UInt8(replyID)])) + Data(payload)
    inbox.receive(replyID, report.fixedLength(64))
  }

  private func handle(_ report: Data) {
    lock.withLock { reports.append(report) }
    XCTAssertEqual(report.first, 1, "Output reports use ID 01")
    switch report[1] {
    case 1: answer([0x5A, 0x5A])
    case 2:
      expected = Int(report.uint32LE(at: 7))
      answer([eraseAck])
    case 3:
      received += 62
      if received >= expected { answer([2]) }
    default: break
    }
  }

  func transport() -> HIDTransport {
    HIDTransport(name: "GD32") { [self] in
      HIDChannel(inbox: inbox, id: 1, size: 64, maximum: 64) { data, id in
        XCTAssertEqual(id, 1)
        self.handle(data)
        return kIOReturnSuccess
      }
    }
  }
}

extension Data {
  fileprivate func uint32LE(at i: Int) -> UInt32 {
    (0..<4).reduce(0) { $0 | UInt32(self[i + $1]) << (8 * $1) }
  }
}

final class ReviewTests: XCTestCase {
  // G161 Replies under ID 01 and ID 02 both complete an update.
  func testFlashAcceptsRepliesUnderAnyReportID() async throws {
    let image = try Firmware(binary: Data((0..<130).map { UInt8($0) }))
    for id: UInt32 in [1, 2] {
      let device = Bootloader(replyID: id)
      let phases = PhaseLog()
      try await Updater(device.transport(), inputSize: 64, outputSize: 64, delay: { _ in })
        .flash(image) { await phases.add($0) }
      let outputs = device.outputs
      XCTAssertEqual(outputs.map { $0[1] }, [1, 2, 3, 3, 3, 4], "ID \(id)")
      XCTAssertEqual(outputs[1].prefix(11), Data([1]) + image.erase)
      XCTAssertEqual(outputs[2].prefix(64), Data([1, 3]) + image.bytes.prefix(62))
      XCTAssertTrue(outputs.allSatisfy { $0.count == 64 })
      let last = await phases.values.last
      XCTAssertEqual(last, .finished)
    }
  }

  func testFlashStopsOnAFailedEraseUnderReportID2() async throws {
    let device = Bootloader(replyID: 2)
    device.eraseAck = 0
    do {
      try await Updater(device.transport(), inputSize: 64, outputSize: 64, delay: { _ in })
        .flash(try Firmware(binary: Data([1, 2, 3])))
      XCTFail("Erase failure ignored")
    } catch G80Error.erase {}
    XCTAssertEqual(device.outputs.map { $0[1] }, [1, 2])
  }

  // G014 The echo may sit anywhere in the nine bytes, on every link.
  func testProbeEchoMatchesAnywhere() async throws {
    let shifted = Data([0x3F]) + G80.echo
    for kind in Interface.allCases {
      let mock = MockTransport(replies: [shifted], maxRead: 2)
      let client = Session(mock, kind: kind)
      try await client.send([G80.restart])
      let writes = await mock.writes
      let unconfirmed = await client.unconfirmed
      XCTAssertEqual(writes, [G80.live, G80.restart])
      XCTAssertFalse(unconfirmed)
    }
  }

  // G014 Over TCP a silent or wrong probe reply warns but does not block.
  func testEthernetProceedsWithoutAProbeReply() async throws {
    for reply in [nil, Data(count: 9)] {
      let mock = MockTransport(replies: reply.map { [$0] } ?? [])
      let client = Session(mock, kind: .ethernet, timeout: .milliseconds(20))
      try await client.send([G80.restart])
      let writes = await mock.writes
      let unconfirmed = await client.unconfirmed
      let open = await mock.isOpen
      XCTAssertEqual(writes, [G80.live, G80.restart])
      XCTAssertTrue(unconfirmed)
      XCTAssertFalse(open)
    }
    let serial = MockTransport()
    do {
      try await Session(serial, kind: .serial, timeout: .milliseconds(20)).send([G80.restart])
      XCTFail("Serial must stay gated")
    } catch TransportError.timeout {}
    let writes = await serial.writes
    XCTAssertEqual(writes, [G80.live])
  }

  // G103, G038 No baud, no software DIP write.
  func testSoftwareDIPNeedsABaud() throws {
    var p = Parameters()
    p.selected = [.density]
    p.indices[.dip] = 0
    p.indices[.density] = 2
    XCTAssertTrue(p.includes(.bits))
    XCTAssertFalse(p.dipWritable)
    XCTAssertFalse(p.sends(.bits))
    XCTAssertThrowsError(try p.write(.bits))
    XCTAssertEqual(try p.writes(), [try Parameter.density.setting(2)])
    try p.apply(Data(count: 5) + Parameter.bits.key + Data([0, 0x7F]), to: .bits)
    XCTAssertEqual(p.dip.baud, 2)
    XCTAssertTrue(p.sends(.bits))
    XCTAssertEqual(try p.writes().last, try p.dip.packet())
    p.dip.baud = 3
    XCTAssertEqual(try p.write(.bits).last, 63)
  }

  // G066 A printer reporting 0 is shown as 0 and written back as 1.
  func testCutBeepAcceptsZero() async throws {
    let reply = Data(count: 5) + Parameter.beep.key + Data([0, 1, 0, 0])
    var p = Parameters()
    try p.apply(reply, to: .beep)
    XCTAssertEqual(p.beep, CutBeep(enabled: 1, count: 0, duration: 0))
    XCTAssertEqual(try p.write(.beep).suffix(3), Data([1, 1, 1]))
    XCTAssertThrowsError(
      try p.apply(Data(count: 5) + Parameter.beep.key + Data([0, 1, 11, 1]), to: .beep))
    var form = Parameters()
    form.selected = [.beep]
    let result = try await Session(
      MockTransport(replies: [Data([0x3F]) + G80.echo, reply]), kind: .usb
    )
    .readSelected(form)
    XCTAssertEqual(result.rejected, [])
    XCTAssertEqual(result.form.beep.count, 0)
    p.ip = "1.2.3.4"
    p.gateway = "1.2.3.1"
    p.mac = "00:47:50:01:02:03"
    for field in Parameter.choices { p.indices[field] = 0 }
    var restored = Parameters()
    try restored.load(p.profile())
    XCTAssertEqual(restored.beep, CutBeep(enabled: 1, count: 1, duration: 1))
  }

  // G159 Short data records and bad checksums name their line.
  func testHexRefusesShortRecordsAndBadChecksums() {
    let full = ":10000000000102030405060708090A0B0C0D0E0F78"
    XCTAssertThrowsError(try Firmware(hex: full + "\n\n:01001000AA45\n:00000001FF")) {
      XCTAssertEqual($0 as? FirmwareFileError, .shortRecord(line: 3))
    }
    // CRLF and a trailing newline parse; only the start address (0, not 0x08004000) is refused.
    XCTAssertThrowsError(try Firmware(hex: full + "\r\n:00000001FF\n")) {
      XCTAssertEqual($0 as? FirmwareFileError, .startAddress(found: 0, expected: Firmware.address))
    }
    XCTAssertThrowsError(
      try Firmware(hex: ":10000000000102030405060708090A0B0C0D0E0F79\n:00000001FF")
    ) {
      XCTAssertEqual($0 as? FirmwareFileError, .checksum(line: 1))
    }
    XCTAssertThrowsError(try Firmware(hex: full + "\n:00000001FE")) {
      XCTAssertEqual($0 as? FirmwareFileError, .checksum(line: 2))
    }
    XCTAssertThrowsError(try Firmware(hex: full + "\n:0000000000\n:00000001FF")) {
      XCTAssertEqual($0 as? FirmwareFileError, .shortRecord(line: 2))
    }
  }
}

/// Intel HEX records with the checksum filled in.
private func hexRecord(_ type: UInt8, _ offset: UInt16, _ data: [UInt8]) -> String {
  let bytes = [UInt8(data.count), UInt8(offset >> 8), UInt8(offset & 0xFF), type] + data
  let sum = UInt8(truncatingIfNeeded: 0x100 - Int(bytes.reduce(UInt8(0), &+)))
  return ":" + (bytes + [sum]).map { String(format: "%02X", $0) }.joined()
}

private func block(_ first: UInt8) -> [UInt8] { (0..<16).map { first &+ $0 } }

final class FirmwareAddressTests: XCTestCase {
  private let eof = ":00000001FF"

  // A genuine layout: extended linear address 0x0800, data at 0x4000 upward.
  func testContiguousRecordsAfterExtendedAddressAreAccepted() throws {
    let text = [
      hexRecord(4, 0, [0x08, 0x00]), hexRecord(0, 0x4000, block(0)), hexRecord(0, 0x4010, block(16)),
      hexRecord(5, 0, [0x08, 0x00, 0x41, 0x01]), eof,
    ].joined(separator: "\n")
    let image = try Firmware(hex: text)
    XCTAssertEqual(image.bytes, Data(0..<32))
    XCTAssertEqual(image.startAddress, 0x0800_4000)
  }

  // A 64 KiB boundary continued with a new extended address stays contiguous.
  func testExtendedAddressContinuationAcrossSegments() throws {
    var lines = [hexRecord(4, 0, [0x08, 0x00])]
    var expected = Data()
    var first: UInt8 = 0
    for offset in stride(from: 0x4000, through: 0xFFF0, by: 16) {
      lines.append(hexRecord(0, UInt16(offset), block(first)))
      expected += block(first)
      first &+= 16
    }
    lines += [hexRecord(4, 0, [0x08, 0x01]), hexRecord(0, 0x0000, block(first)), eof]
    expected += block(first)
    XCTAssertEqual(try Firmware(hex: lines.joined(separator: "\n")).bytes, expected)
  }

  // Extended segment addresses (type 02) shift by 4 bits and count for contiguity. A
  // segment address cannot reach 0x08004000, so the image is refused for its start.
  func testExtendedSegmentAddress() throws {
    let text = [
      hexRecord(2, 0, [0x10, 0x00]), hexRecord(0, 0x0000, block(0)), hexRecord(2, 0, [0x10, 0x01]),
      hexRecord(0, 0x0000, block(16)), eof,
    ].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) {
      XCTAssertEqual($0 as? FirmwareFileError, .startAddress(found: 0x0001_0000, expected: Firmware.address))
    }
  }

  func testOverlappingRecordsAreRefusedWithTheirLine() {
    let text = [hexRecord(0, 0x0000, block(0)), hexRecord(0, 0x0008, block(8)), eof].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) { XCTAssertEqual($0 as? FirmwareFileError, .overlap(line: 2)) }
    // The same address twice, even with identical bytes.
    let twice = [hexRecord(0, 0x0000, block(0)), hexRecord(0, 0x0000, block(0)), eof].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: twice)) { XCTAssertEqual($0 as? FirmwareFileError, .overlap(line: 2)) }
  }

  func testReorderedRecordsAreRefusedWithTheirLine() {
    let text = [hexRecord(0, 0x0010, block(16)), hexRecord(0, 0x0000, block(0)), eof].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) { XCTAssertEqual($0 as? FirmwareFileError, .outOfOrder(line: 2)) }
  }

  func testSparseRecordsAreRefusedWithTheirLine() {
    let text = [hexRecord(0, 0x0000, block(0)), hexRecord(0, 0x0020, block(32)), eof].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) { XCTAssertEqual($0 as? FirmwareFileError, .gap(line: 2)) }
    // An extended address that jumps ahead is a gap as well.
    let jump = [hexRecord(0, 0x0000, block(0)), hexRecord(4, 0, [0x00, 0x01]), hexRecord(0, 0x0010, block(16)), eof]
      .joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: jump)) { XCTAssertEqual($0 as? FirmwareFileError, .gap(line: 3)) }
  }
}

/// Second review, finding 10: erasure always starts at 0x08004000, so a HEX image for any
/// other address is refused, as is data that passes the 32-bit address space.
final class FirmwareStartAddressTests: XCTestCase {
  private let eof = ":00000001FF"

  func testAContiguousImageForAnotherAddressIsRefused() {
    let text = [hexRecord(4, 0, [0x08, 0x00]), hexRecord(0, 0x0000, block(0)), hexRecord(0, 0x0010, block(16)), eof]
      .joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) {
      XCTAssertEqual($0 as? FirmwareFileError, .startAddress(found: 0x0800_0000, expected: 0x0800_4000))
    }
  }

  func testDataPastTheAddressSpaceIsRefusedWithItsLine() {
    let text = [hexRecord(4, 0, [0xFF, 0xFF]), hexRecord(0, 0xFFF8, block(0)), eof].joined(separator: "\n")
    XCTAssertThrowsError(try Firmware(hex: text)) {
      XCTAssertEqual($0 as? FirmwareFileError, .addressOverflow(line: 2))
    }
  }

  func testAnImageAtTheApplicationStartIsAccepted() throws {
    let text = [hexRecord(4, 0, [0x08, 0x00]), hexRecord(0, 0x4000, block(0)), eof].joined(separator: "\n")
    XCTAssertEqual(try Firmware(hex: text).startAddress, Firmware.address)
    // A BIN file carries no address and stays allowed.
    XCTAssertNil(try Firmware(binary: Data([1])).startAddress)
  }
}

private actor PhaseLog {
  var values: [Updater.Phase] = []
  func add(_ phase: Updater.Phase) { values.append(phase) }
}
