import Foundation
import PrinterKit

/// G001, G172 Only the last Ethernet target is persistent.
public enum Preferences {
  /// Default is empty, including when the stored value is not a string.
  public static func host(in defaults: UserDefaults = .standard) -> String {
    defaults.string(forKey: "IP") ?? ""
  }
  /// Retain the text even if not yet a valid address.
  public static func save(_ text: String, in defaults: UserDefaults = .standard) {
    defaults.set(text, forKey: "IP")
  }
}

/// G022–G026 Compatibility state for the dormant dialogs. No system privilege is granted.
public enum Administrator: Equatable {
  case initial, active, locked
  /// Both legacy prompts have empty passwords.
  public static func check(_ password: String) throws {
    guard password.isEmpty else { throw G80Error.password }
  }
  /// Logout after ten minutes of deactivation or inactivity.
  public mutating func expire(idle: Double, inactive: Double) {
    if self == .active, max(idle, inactive) > 600 { self = .locked }
  }
}

// NRBF subset for a single ParaSettings object. Never resolve .NET types,
// instantiate a graph, or interpret references other than prior strings.
private enum Schema {
  static let assembly = "G80Utility_Customer, Version=1.0.0.0, Culture=neutral, PublicKeyToken=null"
  static let type = "G80Utility.Models.ParaSettings"
  static let names = [
    "IpAddress", "Gateway", "MacAddress", "AutoDisconnectIndex", "ConnectClientIndex",
    "EthernetSpeedIndex", "DHCPModeIndex", "USBModeIndex", "USBFixedIndex", "CodePageSetIndex",
    "LanguageSetIndex", "FontBSettingtIndex", "CustomziedFontIndex", "SetDirectionIndex",
    "MotorAccControlIndex", "AccMotorIndex", "PrintSpeedIndex", "DensityIndex",
    "PaperOutReprintIndex",
    "PaperWidthIndex", "HeadCloseCutIndex", "YOffsetIndex", "MACShowIndex", "QRCodeIndex",
    "LogoPrintControlIndex", "DIPSwitchIndex", "CutterCheck", "BeepCheck", "DensityCheck",
    "ChineseForbiddenCheck", "CharNumberCheck", "CashboxCheck", "DIPBaudRateComIndex",
    "CutBeepEnable", "CutBeepTimes", "CutBeepDuration",
  ]
  // String x3, Primitive x33, followed by Int32 x23, Boolean x6, Int32 x4.
  static let types =
    Data(repeating: 1, count: 3) + Data(count: 33) + Data(repeating: 8, count: 23)
    + Data(repeating: 1, count: 6) + Data(repeating: 8, count: 4)
}

private struct Reader {
  var bytes: Data
  mutating func take(_ count: Int) throws -> Data {
    guard count <= bytes.count else { throw G80Error.profile }
    defer { bytes.removeFirst(count) }
    return Data(bytes.prefix(count))
  }
  mutating func byte() throws -> UInt8 { try take(1)[0] }
  mutating func number() throws -> Int { try Int(Int32(bitPattern: take(4).uint32LE(at: 0)!)) }
  mutating func string() throws -> String {
    let first = try byte()
    var count = Int(first & 127)
    if first >= 128 { count += try Int(byte()) << 7 }
    guard count <= 4096, let value = try String(data: take(count), encoding: .utf8) else {
      throw G80Error.profile
    }
    return value
  }
  mutating func index(_ count: Int) throws -> Int {
    let n = try number()
    guard (-1..<count).contains(n) else { throw G80Error.profile }
    return n
  }
}

extension Data {
  fileprivate mutating func number(_ n: Int) { appendUInt32LE(UInt32(truncatingIfNeeded: n)) }
  fileprivate mutating func string(_ value: String) {
    let count = value.utf8.count
    if count >= 128 { append(UInt8(count & 127) | 128) }
    append(UInt8(count >= 128 ? count >> 7 : count))
    append(contentsOf: value.utf8)
  }
}

extension Parameters {
  /// G021 Write the restricted Windows profile, with inverted DIP checkboxes.
  public func profile() throws -> Data {
    let strings = [ip, gateway, mac]
    guard strings.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
      (-1...3).contains(dip.baud), (-1...1).contains(beep.enabled),
      (-1...10).contains(beep.duration), (-1...10).contains(beep.count)
    else { throw G80Error.profile }
    var data = Data([0])
    [1, -1, 1, 0].forEach { data.number($0) }
    data.append(12)
    data.number(2)
    data.string(Schema.assembly)
    data.append(5)
    data.number(1)
    data.string(Schema.type)
    data.number(Schema.names.count)
    for name in Schema.names { data.string(name) }
    data += Schema.types
    data.number(2)
    for (i, value) in strings.enumerated() {
      data.append(6)
      data.number(i + 3)
      data.string(value)
    }
    for field in Parameter.choices {
      let n = indices[field] ?? -1
      guard field.options.indices.contains(n) || (field == .headCut && n == -1) else {
        throw G80Error.profile
      }
      data.number(n)
    }
    for bit in 0..<6 { data.append(dip.checked & (1 << bit) == 0 ? 1 : 0) }
    for n in [dip.baud, beep.enabled, CutBeep.index(beep.count), CutBeep.index(beep.duration)] {
      data.number(n)
    }
    data.append(11)
    return data
  }

  /// G019 Accept only the fixed schema and primitive data. Commit atomically.
  public mutating func load(_ data: Data) throws {
    guard data.count <= 16384 else { throw G80Error.profile }
    var r = Reader(bytes: data)
    guard try r.byte() == 0, try r.number() == 1, try r.number() == -1,
      try r.number() == 1, try r.number() == 0, try r.byte() == 12, try r.number() == 2,
      try r.string() == Schema.assembly, try r.byte() == 5, try r.number() == 1,
      try r.string() == Schema.type, try r.number() == Schema.names.count
    else { throw G80Error.profile }
    for name in Schema.names { guard try r.string() == name else { throw G80Error.profile } }
    guard try r.take(Schema.types.count) == Schema.types, try r.number() == 2 else {
      throw G80Error.profile
    }
    var values: [Int: String] = [:]
    var result = Parameters()
    result.selected = selected
    for path in [\Parameters.ip, \.gateway, \.mac] {
      let tag = try r.byte()
      let id = try r.number()
      if tag == 6 && id > 2 && values[id] == nil {
        values[id] = try r.string()
      } else if tag != 9 {
        throw G80Error.profile
      }
      guard let value = values[id] else { throw G80Error.profile }
      result[keyPath: path] = value
    }
    for field in Parameter.choices { result.indices[field] = try r.index(field.options.count) }
    for bit in 0..<6 {
      let b = try r.byte()
      guard b < 2 else { throw G80Error.profile }
      result.dip.checked |= (1 - b) << bit
    }
    result.dip.baud = try r.index(4)
    result.beep = try CutBeep(
      enabled: r.index(2), count: CutBeep.value(r.index(10)), duration: CutBeep.value(r.index(10)))
    guard try r.byte() == 11, r.bytes.isEmpty else { throw G80Error.profile }
    self = result
  }
}
