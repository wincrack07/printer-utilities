import Foundation
import PrinterKit

/// G159 A HEX file refused before flashing. Lines are numbered from 1.
public enum FirmwareFileError: Error, Equatable, Sendable {
  /// A data record carries fewer than 16 bytes.
  case shortRecord(line: Int)
  /// The record's Intel HEX checksum does not match.
  case checksum(line: Int)
  /// A data record covers bytes an earlier record already supplied.
  case overlap(line: Int)
  /// A data record lies entirely before the data read so far.
  case outOfOrder(line: Int)
  /// A data record starts after the end of the previous one, leaving a hole.
  case gap(line: Int)
  /// The image's first data address is not where the G80 application starts, which is
  /// where the flash is always erased and written.
  case startAddress(found: UInt32, expected: UInt32)
  /// A data record ends past the 32-bit address space.
  case addressOverflow(line: Int)
}

/// G159–G163 Immutable image parsed before enabling the flash command.
public struct Firmware: Sendable {
  /// G163 Fixed GD32 application start, independent of the file format.
  public static let address: UInt32 = 0x0800_4000
  /// G162 Actual, unpadded application bytes.
  public let bytes: Data
  /// Address of the first data record of a HEX file; nil for a BIN file, which carries none.
  public let startAddress: UInt32?

  /// G160 A BIN file contains no host-side header and cannot be validated.
  public init(binary: Data) throws {
    try self.init(binary, startAddress: nil)
  }

  private init(_ binary: Data, startAddress: UInt32?) throws {
    guard !binary.isEmpty, binary.count <= Int(UInt32.max - Self.address) else {
      throw G80Error.firmware
    }
    bytes = Data(binary)
    self.startAddress = startAddress
  }

  /// G159 Preserve the vendor's :1 data selection. Validate records and EOF
  /// before returning an image. Extended addresses do not change the erase address.
  /// Data records under 16 bytes and checksum mismatches are refused with their
  /// line, where the vendor skipped or ignored them and flashed a shifted image.
  ///
  /// Record addresses count, including extended segment (02) and linear (04) addresses:
  /// data must be one contiguous, ascending run. Overlapping, reordered and sparse records
  /// are refused with their line, because flashing their concatenation would place bytes
  /// at the wrong addresses. A record that ends past the 32-bit address space is refused
  /// with its line. The first data address must be ``address``, where the flash is erased
  /// and written; any other start is refused once every record has been checked (see
  /// docs/g80-deviations.md).
  public init(hex: String, progress: (Double) -> Void = { _ in }) throws {
    let lines = hex.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var output = Data()
    var eof = false
    var base: UInt64 = 0
    var start: UInt64?
    var end: UInt64 = 0
    for (i, line) in lines.enumerated() {
      try Task.checkCancellation()
      if line.isEmpty { continue }
      guard !eof, line.first == ":", line.utf8.count <= 521,
        line.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
        let record = Data(hex: String(line.dropFirst()), mode: .strictG80),
        record.count >= 5, record.count == Int(record[0]) + 5
      else { throw G80Error.firmware }
      guard record.reduce(UInt8(0), &+) == 0 else { throw FirmwareFileError.checksum(line: i + 1) }
      switch record[3] {
      case 0:
        guard record[0] >= 16 else { throw FirmwareFileError.shortRecord(line: i + 1) }
        guard record[0] < 32 else { throw G80Error.firmware }
        let address = base + UInt64(record[1]) << 8 + UInt64(record[2])
        let length = UInt64(record[0])
        guard address + length <= UInt64(UInt32.max) + 1 else { throw FirmwareFileError.addressOverflow(line: i + 1) }
        if let first = start {
          if address + length <= first { throw FirmwareFileError.outOfOrder(line: i + 1) }
          if address < end { throw FirmwareFileError.overlap(line: i + 1) }
          if address > end { throw FirmwareFileError.gap(line: i + 1) }
        } else {
          guard address <= UInt64(UInt32.max) else { throw G80Error.firmware }
          start = address
        }
        end = address + length
        output.append(record.dropFirst(4).dropLast())
      case 1:
        guard line.hasPrefix(":00000001") else { throw G80Error.firmware }
        eof = true
      case 2, 4:
        guard record[0] == 2 else { throw G80Error.firmware }
        let value = UInt64(record[4]) << 8 + UInt64(record[5])
        base = record[3] == 2 ? value << 4 : value << 16
      case 3, 5: guard record[0] == 4 else { throw G80Error.firmware }
      default: throw G80Error.firmware
      }
      if i % 128 == 0 { progress(Double(i) / Double(lines.count)) }
    }
    guard eof else { throw G80Error.firmware }
    if let start, start != UInt64(Self.address) {
      throw FirmwareFileError.startAddress(found: UInt32(start), expected: Self.address)
    }
    try self.init(output, startAddress: start.map { UInt32($0) })
    progress(1)
  }

  /// G161 Opcode, little-endian address, reserved zero, unpadded length.
  public var erase: Data {
    var message = Data([2])
    message.appendUInt32LE(Self.address)
    message.append(0)
    message.appendUInt32LE(UInt32(bytes.count))
    return message
  }

  /// G161 Payloads exclude report ID. A short last block deliberately retains
  /// the previous block's suffix, as specified for this bootloader.
  public func blocks() -> AnySequence<Data> {
    AnySequence {
      var cursor = 0
      var packet = Data(count: 63)
      packet[0] = 3
      return AnyIterator<Data> {
        guard cursor < bytes.count else { return nil }
        let end = min(cursor + 62, bytes.count)
        packet.replaceSubrange(1..<(1 + end - cursor), with: bytes[cursor..<end])
        cursor = end
        return packet
      }
    }
  }

}

/// G161 A single in-flight update. Real HID writes use ID 1 exactly once and
/// replies are accepted under any report ID.
/// Mock transports accept payloads without the ID just like PrinterKit's stream API.
public actor Updater {
  /// Observable protocol milestones. No write is retried.
  public enum Phase: Equatable, Sendable {
    case options, erasing
    case sending(Double)
    case finished
  }
  private var busy = false
  /// Reports handed to the transport so far, counted just before each write call: once it is
  /// above zero the bootloader may have received part of the update.
  public private(set) var reportsHandedOver = 0
  private let transport: any PrinterTransport
  private let inputSize: Int
  private let outputSize: Int
  private let delay: @Sendable (Duration) async throws -> Void
  /// Provide both descriptor sizes, including the report ID.
  package init(
    _ transport: any PrinterTransport, inputSize: Int, outputSize: Int,
    delay: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.transport = transport
    self.inputSize = inputSize
    self.outputSize = outputSize
    self.delay = delay
  }

  private func issue(_ payload: Data) async throws {
    try Task.checkCancellation()
    try await transport.discardInput()
    reportsHandedOver += 1
    if let hid = transport as? HIDTransport {
      try await hid.setOutputReport(payload, id: 1, size: outputSize, timeout: .seconds(2))
    } else {
      try await transport.write(payload, options: .init(timeout: .seconds(2)))
    }
  }

  /// The vendor reader drops the first byte of any input report without checking
  /// its ID. GD32 bootloaders commonly answer under report ID 02.
  private func reply(_ timeout: Duration) async throws -> Data {
    if let hid = transport as? HIDTransport {
      return try await hid.getNextInputReport(size: inputSize, timeout: timeout)
    }
    return try await transport.read(exactly: 1, timeout: timeout)
  }

  /// Read option, erase, transfer, wait for final ACK and leave IAP.
  public func flash(_ image: Firmware, progress: @Sendable (Phase) async -> Void = { _ in })
    async throws
  {
    guard !busy else { throw G80Error.busy }
    guard (2...65536).contains(inputSize), (64...65536).contains(outputSize) else {
      throw G80Error.firmware
    }
    busy = true
    defer { busy = false }
    do {
      try await transport.open()
      await progress(.options)
      try await issue(Data([1]))
      try await delay(.seconds(2))
      _ = try await reply(.seconds(3))
      await progress(.erasing)
      try await issue(image.erase)
      try await delay(.milliseconds(500))
      guard try await reply(.seconds(10)).first == 1 else { throw G80Error.erase }
      await progress(.sending(0))
      var sent = 0
      for block in image.blocks() {
        try await issue(block)
        sent = min(image.bytes.count, sent + 62)
        if sent == image.bytes.count || sent % (62 * 64) == 0 {
          await progress(.sending(Double(sent) / Double(image.bytes.count)))
        }
      }
      guard try await reply(.seconds(1)).first == 2 else { throw G80Error.flash }
      try await issue(Data([4]))
      await transport.close()
      await progress(.finished)
    } catch {
      await transport.close()
      throw error
    }
  }
}
