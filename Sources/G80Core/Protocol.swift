import Foundation
import ImageIO
import PrinterKit

/// Recoverable problems surfaced through the app's string catalog.
public enum G80Error: String, Error, Sendable {
  case invalid = "Invalid value"
  case reply = "Unexpected printer reply"
  case busy = "Printer busy"
  case profile = "Invalid parameter file"
  case wireless = "Enter 1–16 encoded bytes"
  case firmware = "Invalid or unsupported firmware"
  case erase = "Memory erase failed"
  case flash = "Firmware write failed"
  case gallery = "Select 1–255 logos up to 640 × 2304 pixels"
  case target = "Select a printer"
  case password = "Incorrect password"
  /// More bytes in one write than the link can send in 30 minutes
  /// (``Session/largestWrite(bytesPerSecond:)``).
  case tooLarge = "Too large to send in one transfer"
}

/// G010–G012. Values are the on-wire selector bytes.
public enum Interface: UInt8, CaseIterable, Sendable {
  case serial = 1
  case usb, ethernet
  /// Interface-specific echo request.
  public var probe: Data { Data([31, 27, 16, rawValue, 0]) }
  /// Full expected echo, excluding any live status byte.
  public var echo: Data { Data([31, 27, 31, 72, 70, 16, rawValue, 0]) }
  /// G005 Ordered connection bauds (distinct from DIP order).
  public static let bauds = [9600, 19200, 38400, 115200]
}

/// Ordinary command builders. No extra line endings or implicit resets.
public enum G80 {
  static let p = Data([31, 27, 31])
  static let h = p + Data("SZJBZF".utf8)
  /// G013 Feed and cut are separate writes.
  public static let feed = Data([10, 10, 10])
  /// G013, G132, G148 Feed to cut position and cut.
  public static let cut = Data([29, 86, 66, 0])
  /// G014, G165 Live status and ordinary connection gate.
  public static let live = Data([31, 27, 16, 4, 0])
  /// Required prefix of a communication check.
  public static let echo = Data([31, 27, 31, 72, 70, 16, 4, 0])
  /// G015, G154 Machine information request.
  public static let identity = h + Data([0x12, 1, 1])
  /// G020 Reboot.
  public static let restart = h + Data([0x11, 0, 0])
  /// G028 Print one line.
  public static let line = Data([10])
  /// G108 The almost-blank replacement logo has one set pixel.
  public static let clearLogo = Data([28, 113, 1, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1])
  /// G119 Read counters.
  public static let counters = Data([31, 27, 0x41, 0x31, 1])
  /// G127, G156 Clear all statistics.
  public static let clearAll = h + Data([0x41, 0x30, 2])
  /// G128 Power and thermal status.
  public static let detail = Data([31, 27, 0x42, 1, 1])
  /// G168 Dormant command, reply length unknown.
  public static let softwareDate = Data([31, 27, 16, 5, 0])

  /// G009, G067–G068 Canonical decimal IPv4 with a nonzero first octet.
  public static func ipv4(_ value: String) throws -> Data {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4, parts[0] != "0" else { throw G80Error.invalid }
    return try Data(
      parts.map {
        guard let n = UInt8($0), String(n) == $0 else { throw G80Error.invalid }
        return n
      })
  }

  /// G016, G155 Fixed 32-byte field, zero-padded. Longer text loses whole trailing
  /// characters, so a multibyte character is never split.
  public static func serial(_ text: String, encoding: PrinterTextEncoding) throws -> Data {
    guard !text.isEmpty else { throw G80Error.invalid }
    var value = text
    var bytes = try encoding.encode(value, unmappable: .fail)
    while bytes.count > 32 {
      value.removeLast()
      bytes = try encoding.encode(value, unmappable: .fail)
    }
    return h + Data([0x12, 1, 2]) + bytes.fixedLength(32)
  }

  /// G027, G031 Convert the current editor without appending terminators.
  public static func transfer(_ text: String, hex: Bool, encoding: PrinterTextEncoding) throws
    -> Data
  {
    try hex ? HexCodec.parse(text, mode: .strictG80) : encoding.encode(text, unmappable: .fail)
  }

  /// G030 Decode an editor file with Windows BOM detection and UTF-8 fallback.
  public static func textFile(_ bytes: Data) throws -> String {
    let encoding: String.Encoding
    if bytes.starts(with: [0, 0, 254, 255]) || bytes.starts(with: [255, 254, 0, 0]) {
      encoding = .utf32
    } else if bytes.starts(with: [255, 254]) || bytes.starts(with: [254, 255]) {
      encoding = .utf16
    } else {
      encoding = .utf8
    }
    guard var text = String(data: bytes, encoding: encoding) else { throw G80Error.invalid }
    if text.first == "\u{feff}" { text.removeFirst() }
    return text
  }

  /// G032 Positive decimal milliseconds only.
  public static func interval(_ text: String) throws -> Duration {
    guard let n = Int32(text), n > 0, text.utf8.allSatisfy({ (48...57).contains($0) }) else {
      throw G80Error.invalid
    }
    return .milliseconds(n)
  }

  /// G105 Validate dimensions before allocating a full color bitmap.
  public static func logo(_ url: URL) throws -> MonoBitmap {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = info[kCGImagePropertyPixelWidth] as? Int,
      let height = info[kCGImagePropertyPixelHeight] as? Int,
      (1...640).contains(width), (1...2304).contains(height)
    else { throw G80Error.gallery }
    return try MonoBitmap.load(contentsOf: url, conversion: .average, threshold: .iterativeG80)
  }

  /// G107 Pack the complete gallery with right-aligned bottom groups.
  public static func logos(_ images: [MonoBitmap]) throws -> Data {
    guard (1...255).contains(images.count),
      images.allSatisfy({
        (1...640).contains($0.width) && (1...2304).contains($0.height)
      })
    else { throw G80Error.gallery }
    return try ESCPOS.defineNV(images, alignment: .bottom)
  }

  /// G109–G110 Zero-based magnification, one-based logo number.
  public static func printLogo(_ number: String, scale: Int) throws -> Data {
    guard let n = UInt8(number), n > 0, (0...3).contains(scale) else { throw G80Error.invalid }
    return Data([28, 112, n, UInt8(scale)])
  }
}

/// G129–G139, G145–G153. Separate jobs stay separate on the wire.
public enum PrinterTest: String, CaseIterable, Sendable {
  case short = "Short self-test"
  case long = "Long self-test"
  case uniformity = "Uniformity test"
  case beep = "Beeper test"
  case drawer = "Open drawer"
  case qr = "QR"
  case general = "General commands"
  case page = "Page mode"
  case sdram = "SDRAM test"
  case flash = "Flash test"
  /// Send as a single logical write.
  public var packet: Data {
    switch self {
    case .short: return G80.h + Data([0x43, 0x11, 0])
    case .long: return G80.h + Data([0x43, 0x16, 0])
    case .uniformity: return Jobs.uniformity
    case .beep: return G80.h + Data([0x43, 0x13, 0])
    case .drawer: return G80.h + Data([0x43, 0x14, 0])
    case .qr: return Jobs.qr
    case .general: return Jobs.general
    case .page: return Jobs.page
    case .sdram: return G80.h + Data([0x44, 0x10, 0])
    case .flash: return G80.h + Data([0x44, 0x11, 0])
    }
  }
  /// G135–G137, G151–G153 Command test order for both panels.
  public static func jobs(_ selected: Set<PrinterTest>) -> [Data] {
    [PrinterTest.qr, .general, .page].filter(selected.contains).map(\.packet)
  }
}

/// G121–G126. Only the first five counters have known reply offsets.
public enum Counter: UInt8, CaseIterable, Sendable {
  case feed = 0x11
  case printed, cuts, opened, empty, errors
  /// Clear only this statistic.
  public var clear: Data { G80.h + Data([0x41, rawValue, 2]) }
  /// G119 Preserve signed 32-bit display, unsigned 16-bit event counts.
  public static func parse(_ reply: Data) throws -> [Counter: Int] {
    guard reply.count == 30 else { throw G80Error.reply }
    func signed(_ offset: Int) -> Int { Int(Int32(bitPattern: reply.uint32BE(at: offset)!)) }
    return [
      .feed: signed(8), .printed: signed(12), .cuts: signed(16),
      .opened: Int(reply.uint16BE(at: 20)!), .empty: Int(reply.uint16BE(at: 22)!),
    ]
  }
}

extension Data {
  // The legacy readers map bytes to scalars directly, including embedded NUL.
  fileprivate func characters(_ range: Range<Int>) -> String {
    String(String.UnicodeScalarView(bytes(at: range)!.map(UnicodeScalar.init)))
  }
}

/// G140–G144 Bluetooth is read-only.
public enum Wireless: UInt8, CaseIterable, Sendable {
  case bluetooth = 0x19
  case name = 0x20
  case password = 0x21
  /// Request 24 bytes.
  public var read: Data { G80.h + Data([0x30, rawValue, 1]) }
  /// Parse a fixed-width name or password.
  public static func parse(_ data: Data) throws -> String {
    guard data.count == 24 else { throw G80Error.reply }
    return data.characters(8..<24)
  }
  /// Write a Wi-Fi field, padded without splitting characters.
  public func write(_ value: String, encoding: PrinterTextEncoding) throws -> Data {
    let data = try encoding.encode(
      value.replacingOccurrences(of: "\0", with: ""), unmappable: .fail)
    guard self != .bluetooth, (1...16).contains(data.count) else { throw G80Error.wireless }
    return G80.h + Data([0x30, rawValue, 2]) + data.fixedLength(16)
  }
}

/// G015, G154 Parsed identity, including original byte padding.
public struct Identity: Sendable {
  /// Fixed 32-character serial field.
  public let serial: String
  /// Model, version and build date.
  public let model: String
  /// Require a complete identity before slicing.
  public init(_ data: Data) throws {
    guard data.count == 70 else { throw G80Error.reply }
    serial = data.characters(8..<40)
    var prefix = data.characters(40..<50)
    if prefix.first == "_" { prefix.removeFirst() }
    model =
      prefix.replacingOccurrences(of: " ", with: "") + data.characters(50..<60) + "："
      + data.characters(60..<70)
  }
}

/// G128, G165 Active-low status flags and optional sensor readings.
public struct Status: Sendable {
  /// Localizable fault keys in wire order. Empty means ready.
  public let faults: [String]
  /// Voltage in volts, detailed response only.
  public let voltage: Double?
  /// Head temperature in degrees, detailed response only.
  public let temperature: Int?
  /// Parse either live or detailed status at the requested length.
  public init(_ data: Data, detailed: Bool = false) throws {
    guard data.count == (detailed ? 13 : 9), let mask = data.byte(at: 8) else {
      throw G80Error.reply
    }
    let names = [
      "Head open", "Paper out", "Cutter error", "Drawer open", "Head overheated", "Printer error",
    ]
    faults = names.indices.filter { mask & (1 << $0) == 0 }.map { names[$0] }
    voltage = data.uint16BE(at: 9).map { Double($0) / 1000 }
    temperature = data.uint16BE(at: 11).map(Int.init)
  }
}
