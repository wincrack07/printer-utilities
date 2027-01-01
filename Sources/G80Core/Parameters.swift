import Foundation
import PrinterKit

/// G039–G066 Read keys in batch order. Raw values are the two literal key bytes.
public enum Parameter: UInt16, CaseIterable, Sendable {
  case ip = 0x3010
  case gateway, mac, disconnect, clients, speed, dhcp, usb, fixed
  case page = 0x3136
  case language = 0x3128
  case fontB = 0x3123
  case custom = 0x3129
  case direction = 0x3113
  case motor, acceleration
  case printSpeed = 0x3131
  case density = 0x3127
  case reprint = 0x3121
  case width = 0x3130
  case headCut = 0x3117
  case offset
  case macDisplay = 0x3124
  case qr
  case logo = 0x3120
  case dip = 0x3134
  case bits
  case beep = 0x3132

  /// G035–G036 The software DIP value has no checkbox.
  public static let selectable = Set(allCases).subtracting([.bits])
  /// Profile and picker order.
  public static let choices = Array(allCases.dropFirst(3).dropLast(2))
  /// Exact expected response size.
  public var length: Int {
    switch self {
    case .ip, .gateway: return 12
    case .mac: return 14
    case .printSpeed: return 10
    case .beep: return 11
    default: return 9
    }
  }
  /// Match only this field in the header, never keys embedded in the value.
  public var key: Data { Data([UInt8(rawValue >> 8), UInt8(truncatingIfNeeded: rawValue)]) }
  /// G039–G066 One read per selected field.
  public var read: Data { G80.h + key + Data([1]) }

  /// Labels in the exact write-index order.
  public var options: [String] {
    switch self {
    case .disconnect: return ["N/A"] + (1...9).map { "\($0) min" }
    case .clients: return ["1", "2"]
    case .speed: return ["10Base", "10Base/100Base"]
    case .dhcp: return ["Static", "Mode 1", "Mode 2", "Mode 3"]
    case .usb: return ["VCOM", "UTP"]
    case .fixed: return ["Unfixed", "Fixed"]
    case .page: return CodePage.all.map(\.label)
    case .language:
      return ["GB18030", "BIG5", "Korean", "Japanese", "Japanese SHIFT JIS", "Japanese JI"]
    case .fontB: return ["Unsupported", "Supported"]
    case .custom: return ["Disabled", "Enabled"]
    case .direction: return ["80250N", "H80250"]
    case .motor, .reprint, .qr: return ["Off", "On"]
    case .acceleration: return ["1.0", "0.8", "0.6", "0.4", "0.2"]
    case .printSpeed: return ["200 mm/s", "250 mm/s", "300 mm/s"]
    case .density: return (1...10).map(String.init)
    case .width: return ["58 mm", "80 mm"]
    case .headCut: return ["No cut", "Cut"]
    case .offset: return ["1.0", "0.5"]
    case .macDisplay: return ["Decimal", "Hexadecimal"]
    case .logo: return ["No logo", "Print logo"]
    case .dip: return ["Software DIP", "Hardware DIP"]
    default: return []
    }
  }

  /// G070–G075, G079, G081–G095, G104. Read values often differ from write suffixes.
  public func setting(_ index: Int) throws -> Data {
    guard options.indices.contains(index) else { throw G80Error.invalid }
    let n = UInt8(index)
    func packet(_ prefix: String, _ values: [UInt8]) -> Data {
      G80.p + Data(hex: prefix)! + Data([values[index]])
    }
    switch self {
    case .disconnect:
      return G80.p + Data(hex: "95 01 02 03 11 12 13")! + Data([n == 0 ? 0x55 : 0x33, n])
    case .clients: return packet("99 01 02 03 11 12 13", [0x55, 0x33])
    case .speed: return packet("9D 11 12 13 01 02 03", [0x33, 0x55])
    case .dhcp: return packet("10 13 14 15 19 18 17", [0x11, 0x22, 0x33, 0x44])
    case .usb: return packet("A3 16 17 18 19 18 17", [0x67, 0x76])
    case .fixed: return packet("9C 11 12 13 01 02 03", [0x55, 0x33])
    case .page: return CodePage.all[index].setting
    case .language:
      if n < 4 { return packet("EE 11 12 13", [0x55, 0x33, 0x66, 0x44]) + Data([10]) }
      return G80.p + Data(hex: "9E 11 12 13 01 02 03")! + Data([n == 4 ? 0x55 : 0x33])
    case .fontB: return packet("E5 09 06 03", [0x77, 0xaa])
    case .custom, .motor, .headCut, .offset, .logo: return G80.h + key + Data([2, n])
    case .direction: return packet("92 10 11 12 15 16 17", [0x33, 0x55])
    case .acceleration: return packet("16 19 16 18 15 17 14", [1, 2, 3, 4, 5])
    case .printSpeed: return packet("96 01 02 03 11 12 13", [0x66, 0x55, 0x33])
    case .density: return packet("A9 06 05 04 03 02 01", [0x16, 0x61, 1, 2, 3, 4, 5, 6, 7, 8])
    case .reprint: return packet("F4 11 22 33", [0x33, 0x55])
    case .width: return packet("A4 01 02 03 11 12 13", [0x33, 0x55])
    case .macDisplay: return packet("A5 04 05 06 09 08 07", [0x23, 0x22])
    case .qr: return packet("94 01 02 03 11 12 13", [0x55, 0x33])
    case .dip: return packet("C0 15 14 13 12 11 10", [0x77, 0xaa])
    default: throw G80Error.invalid
    }
  }
}

/// G096–G103 Six inverted checkboxes and a non-linear baud selector.
public struct DIP: Equatable, Sendable {
  /// Ordered speeds and corresponding masks.
  public static let bauds = [19200, 9600, 115200, 38400]
  private static let masks: [UInt8] = [192, 128, 64, 0]
  /// Set bits indicate checked controls, from cutter through drawer.
  public var checked: UInt8 = 0
  /// -1 means unset. The vendor then wrote mask 00, silently choosing 38400,
  /// so an unset baud cannot be written.
  public var baud = -1
  /// Default or decoded software switches.
  public init(_ byte: UInt8? = nil) {
    if let byte {
      checked = ~byte & 63
      baud = Self.masks.firstIndex(of: byte & 192)!
    }
  }
  /// G103 Write all switches once a baud is chosen or read.
  public func packet() throws -> Data {
    guard (0...3).contains(baud) else { throw G80Error.invalid }
    return G80.p + Data([0xa1, 16, 17, 18, 19, 20, 21, Self.masks[baud] | (~checked & 63)])
  }
}

/// G076–G078 The three buttons share one packet.
public struct CutBeep: Equatable, Sendable {
  /// Enable picker index, 0 off or 1 on, -1 for unselected.
  public var enabled: Int
  /// Beep count and duration as printer values 1…10, -1 for unselected. A
  /// printer may report 0, which is kept for display and written back as 1.
  public var count: Int, duration: Int
  /// Unselected values are allowed independently.
  public init(enabled: Int = -1, count: Int = -1, duration: Int = -1) {
    self.enabled = enabled
    self.count = count
    self.duration = duration
  }
  /// Write duration before count. The reply uses the opposite order. An
  /// unselected value writes 0, as the vendor's empty picker did.
  public func packet() throws -> Data {
    guard self != CutBeep(), (-1...1).contains(enabled), (-1...10).contains(count),
      (-1...10).contains(duration)
    else { throw G80Error.invalid }
    var data = G80.h + Parameter.beep.key + Data([2])
    if enabled >= 0 { data.append(UInt8(enabled)) }
    return data + Data([Self.wire(duration), Self.wire(count)])
  }
  private static func wire(_ value: Int) -> UInt8 { value < 0 ? 0 : UInt8(min(max(value, 1), 10)) }
  /// What ``packet()`` writes: the enable flag when selected, then duration and count as the
  /// printer receives them (an unselected value as 0, others clamped to 1…10).
  public var written: (enabled: Int?, duration: Int, count: Int) {
    (enabled >= 0 ? enabled : nil, Int(Self.wire(duration)), Int(Self.wire(count)))
  }
  /// The vendor profile stores picker indices 0…9 for values 1…10.
  static func index(_ value: Int) -> Int { value < 0 ? -1 : min(max(value, 1), 10) - 1 }
  static func value(_ index: Int) -> Int { index < 0 ? -1 : index + 1 }
}

/// Editable form. Selection is session state, excluded from saved profiles.
public struct Parameters: Equatable, Sendable {
  /// Current address fields. MAC is for display only.
  public var ip = "", gateway = "", mac = ""
  /// Picker indices by field. Missing entries mean unselected.
  public var indices: [Parameter: Int] = [.headCut: 0]
  /// Current software DIP and beeper settings.
  public var dip = DIP()
  /// Current cut beep controls.
  public var beep = CutBeep()
  /// G035–G036 Checked batch fields.
  public var selected = Parameter.selectable
  /// Initial state matches the customer window.
  public init() {}
  /// G027 Automatic host encoding rule.
  public var encoding: PrinterTextEncoding { indices[.language] == 1 ? .big5 : .gb18030 }
  /// G037–G038 DIP values depend solely on Software mode.
  public func includes(_ field: Parameter) -> Bool {
    field == .bits ? indices[.dip] == 0 : selected.contains(field)
  }
  /// G039–G066 Validate the key and value before changing the form.
  public mutating func apply(_ data: Data, to field: Parameter) throws {
    guard data.count == field.length, data.prefix(8).range(of: field.key) != nil else {
      throw G80Error.reply
    }
    let bytes = Array(data.dropFirst(8))
    let value = Int(bytes[0])
    let index: Int?
    switch field {
    case .ip, .gateway:
      let address = bytes.map(String.init).joined(separator: ".")
      if field == .ip { ip = address } else { gateway = address }
      return
    case .mac:
      mac = HexCodec.format(Data(bytes), separator: ":")
      return
    case .bits:
      dip = DIP(bytes[0])
      return
    case .beep:
      guard value <= 1, bytes[1] <= 10, bytes[2] <= 10 else { throw G80Error.reply }
      beep = CutBeep(enabled: value, count: Int(bytes[1]), duration: Int(bytes[2]))
      return
    case .clients, .language, .density: index = value - 1
    case .page: index = CodePage.all.firstIndex { $0.id == bytes[0] }
    case .acceleration: index = [10, 8, 6, 4, 2].firstIndex(of: value)
    case .printSpeed: index = [200, 250, 300].firstIndex(of: data.uint16BE(at: 8)!)
    default: index = value
    }
    guard let index, field.options.indices.contains(index) else { throw G80Error.reply }
    indices[field] = index
  }

  /// G067–G104 Build a single setter, regardless of the inclusion checkbox.
  public mutating func write(_ field: Parameter, random: () -> UInt8 = { .random(in: 0...254) })
    throws -> Data
  {
    switch field {
    case .ip: return try G80.p + Data([0x91, 0, 0x49, 0x50]) + G80.ipv4(ip)
    case .gateway: return try G80.h + field.key + Data([2]) + G80.ipv4(gateway)
    case .mac:
      let address = Data([0, 0x47, 0x50, random(), random(), random()])
      mac = HexCodec.format(address, separator: ":")
      return G80.p + Data([0x91, 0, 0x49, 0x44]) + address
    case .bits:
      guard indices[.dip] == 0 else { throw G80Error.invalid }
      return try dip.packet()
    case .beep: return try beep.packet()
    default: return try field.setting(indices[field] ?? -1)
    }
  }

  /// G103 The software switches can be written: Software mode and a baud chosen or read.
  public var dipWritable: Bool { indices[.dip] == 0 && dip.baud >= 0 }

  /// G038 Selected fields that Write selected sends. The software switches wait
  /// for a baud.
  public func sends(_ field: Parameter) -> Bool {
    field == .bits ? dipWritable : includes(field)
  }

  /// G038 Preflight all written fields before sending any packet.
  public mutating func writes() throws -> [Data] {
    var result = [Data]()
    for field in Parameter.allCases where sends(field) { result.append(try write(field)) }
    return result
  }
}
