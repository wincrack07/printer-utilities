import Foundation
import G80Core
import POSTestCore
import PrinterKit
import UtilitiesCore

// Home offers the everyday jobs in plain language. Every control maps to a function the two
// original tools already have; `docs/home.md` lists each one with its checklist row. Nothing
// here builds bytes of its own: each builder calls the G80 or POS function and returns its
// output unchanged.

/// One card on Home.
public enum HomeJob: String, CaseIterable, Sendable {
  case network, beep, characters, paper, test

  /// The card's title (catalog key).
  public var title: String {
    switch self {
    case .network: return "Network"
    case .beep: return "Beep"
    case .characters: return "Characters"
    case .paper: return "Paper and cutting"
    case .test: return "Test"
    }
  }

  /// The card's SF Symbol.
  public var symbol: String {
    switch self {
    case .network: return "network"
    case .beep: return "speaker.wave.2"
    case .characters: return "character.book.closed"
    case .paper: return "scissors"
    case .test: return "checkmark.seal"
    }
  }
}

/// One control of a Home card.
public enum HomeControl: String, CaseIterable, Sendable {
  /// A fixed address: IP and gateway (G80), or IP, mask and gateway (POS).
  case address
  /// DHCP on or off.
  case dhcp
  /// Search the local network for printers and use one.
  case findPrinters
  /// The printer's buzzer.
  case beeper
  /// A beep when the paper is cut (G80 `CutBeep`, POS cut with beep).
  case cutBeep
  /// Chinese (double-byte) characters.
  case chineseMode
  /// The character table for accented letters.
  case characterSet
  /// Print the characters sample.
  case printSample
  case paperWidth
  /// Cut automatically.
  case autoCut
  case density
  case testPage
  case cut
  case drawer

  /// The card it belongs to.
  public var job: HomeJob {
    switch self {
    case .address, .dhcp, .findPrinters: return .network
    case .beeper, .cutBeep: return .beep
    case .chineseMode, .characterSet, .printSample: return .characters
    case .paperWidth, .autoCut, .density: return .paper
    case .testPage, .cut, .drawer: return .test
    }
  }

  /// Whether it changes a setting stored in the printer, so it asks first.
  public var changesSetting: Bool {
    switch self {
    case .findPrinters, .printSample, .testPage, .cut, .drawer: return false
    default: return true
    }
  }

  /// The row title (catalog key).
  public var title: String {
    switch self {
    case .address: return "Fixed address"
    case .dhcp: return "DHCP"
    case .findPrinters: return "Printers on this network"
    case .beeper: return "Beeper"
    case .cutBeep: return "On cut"
    case .chineseMode: return "Chinese characters"
    case .characterSet: return "Character set"
    case .printSample: return "Print characters"
    case .paperWidth: return "Paper width"
    case .autoCut: return "Automatic cut"
    case .density: return "Print density"
    case .testPage: return "Print test page"
    case .cut: return "Cut paper"
    case .drawer: return "Open drawer"
    }
  }

  /// The name a confirmation gives the setting, read without its card (catalog key).
  public var summaryTitle: String { self == .cutBeep ? "Beep on cut" : title }

  /// The confirmation question for a setting (catalog key).
  public var question: String {
    switch self {
    case .address: return "Change the printer's network address?"
    case .dhcp: return "Change the printer's DHCP setting?"
    case .beeper: return "Change the printer's beeper?"
    case .cutBeep: return "Change the beep on cut?"
    case .chineseMode: return "Change Chinese characters?"
    case .characterSet: return "Change the printer's character set?"
    case .paperWidth: return "Change the paper width?"
    case .autoCut: return "Change automatic cut?"
    case .density: return "Change the print density?"
    default: return ""
    }
  }

  /// Controls each printer family has a command for. A control missing here is not shown.
  ///
  /// - G80: the vendor command set of G80 Utility.
  /// - POS: the commands of POS Printer Test. It has no read commands; its buzzer command
  ///   sits in the P76 group of the original and is offered only for a POS-76 printer.
  public static func offered(for family: Tool, model: PrinterModel) -> [HomeControl] {
    switch family {
    case .g80:
      return [.address, .findPrinters, .beeper, .cutBeep, .chineseMode, .characterSet, .printSample, .paperWidth,
              .autoCut, .density, .testPage, .cut, .drawer]
    case .pos:
      return [.address, .dhcp, .findPrinters] + (model == .pos76 ? [.beeper] : []) + [.cutBeep, .characterSet,
              .printSample, .paperWidth, .density, .testPage, .cut, .drawer]
    }
  }

  /// Whether the family can read the current value back.
  public func readable(by family: Tool) -> Bool {
    guard family == .g80 else { return false }
    switch self {
    case .address, .beeper, .cutBeep, .chineseMode, .characterSet, .paperWidth, .autoCut, .density: return true
    default: return false
    }
  }
}

/// A character set offered by language. Each names a printer table present in both tools'
/// code page lists (G80 `CodePage.all`, POS `PrinterCodePage.all`) and the Mac encoding the
/// sample is printed in.
public struct HomeCharacterSet: Identifiable, Hashable, Sendable {
  /// The title (catalog key).
  public let id: String
  /// The printer's table number (ESC t n in G80, `1F 1B 1F FF n` in POS).
  public let codePage: UInt8
  /// The Windows code page the sample text is encoded in.
  public let windowsCodePage: Int

  /// The Mac encoding for the sample.
  public var encoding: PrinterTextEncoding { PrinterTextEncoding.windowsCodePage(windowsCodePage) ?? .windows1252 }

  /// Offered sets, in menu order.
  public static let all: [HomeCharacterSet] = [
    HomeCharacterSet(id: "Spanish / Western Europe", codePage: 16, windowsCodePage: 1252),
    HomeCharacterSet(id: "Portuguese", codePage: 3, windowsCodePage: 860),
    HomeCharacterSet(id: "English (US)", codePage: 0, windowsCodePage: 437),
    HomeCharacterSet(id: "Central Europe", codePage: 18, windowsCodePage: 852),
    HomeCharacterSet(id: "Cyrillic", codePage: 17, windowsCodePage: 866),
  ]

  /// The set for a printer table number, if Home offers it.
  public static func forCodePage(_ number: UInt8) -> HomeCharacterSet? { all.first { $0.codePage == number } }
}

/// What the user asked for on Home, with every value resolved.
public enum HomeRequest: Equatable, Sendable {
  case address(ip: String, mask: String, gateway: String)
  case dhcp(Bool)
  case beeper(Bool)
  case cutBeep(Bool)
  case chineseMode(Bool)
  case characterSet(HomeCharacterSet)
  case printSample(HomeCharacterSet)
  /// An index into ``HomeOptions/widths(for:)``.
  case paperWidth(Int)
  case autoCut(Bool)
  /// A level from ``HomeOptions/densities(for:)``.
  case density(Int)
  case testPage
  case cut
  case drawer

  /// The control it belongs to.
  public var control: HomeControl {
    switch self {
    case .address: return .address
    case .dhcp: return .dhcp
    case .beeper: return .beeper
    case .cutBeep: return .cutBeep
    case .chineseMode: return .chineseMode
    case .characterSet: return .characterSet
    case .printSample: return .printSample
    case .paperWidth: return .paperWidth
    case .autoCut: return .autoCut
    case .density: return .density
    case .testPage: return .testPage
    case .cut: return .cut
    case .drawer: return .drawer
    }
  }
}

/// Choices each family's commands accept.
public enum HomeOptions {
  /// Paper widths: G80's two (G090), POS Printer Test's eight print widths (row 66).
  public static func widths(for family: Tool) -> [String] {
    switch family {
    case .g80: return Parameter.width.options
    case .pos: return POSOptions.paperWidths.map { "\($0) mm" }
    }
  }

  /// Density levels: G80 1…10 (G088), POS 1…8 (row 68).
  public static func densities(for family: Tool) -> ClosedRange<Int> {
    family == .g80 ? 1...10 : 1...8
  }
}

/// What the user typed or chose on Home's cards, for one printer and family. A nil choice
/// shows the value read, or the default.
public struct HomeForm: Equatable, Sendable {
  public var ip = "", mask = "", gateway = ""
  public var dhcp: Bool?
  /// On/off choices by control.
  public var switches: [HomeControl: Bool] = [:]
  public var characterSet: HomeCharacterSet?
  /// An index into ``HomeOptions/widths(for:)``.
  public var widthIndex: Int?
  public var density: Int?
  /// Settings sent to a printer that cannot report them back (POS), by control: the row
  /// shows them as the printer's value until the form starts over.
  public var sent: [HomeControl: HomeRequest] = [:]

  public init() {}

  /// Forget the choice for a control, so it shows the value read.
  mutating func clear(_ control: HomeControl) {
    switch control {
    case .beeper, .cutBeep, .chineseMode, .autoCut: switches[control] = nil
    case .characterSet: characterSet = nil
    case .paperWidth: widthIndex = nil
    case .density: density = nil
    default: break
    }
  }
}

/// Why Home cannot build a request.
public enum HomeProblem: Error, Equatable, Sendable {
  /// The value depends on settings that must be read from the printer first.
  case readFirst
  /// A typed address is not valid.
  case invalidAddress(String)
  /// The family has no command for this control.
  case notOffered
  /// Another write may have changed the values a packet would carry unchanged.
  case readAgain
  /// The printer did not report the new address at that address.
  case addressNotConfirmed
}

/// G80's software DIP switches that Home changes, by bit (`DIP.switches`).
enum HomeDIP {
  static let cutter = 0, beeper = 1, prohibitChinese = 3

  /// Whether the switch's job is on: the beeper sounds, Chinese is allowed, the cutter cuts.
  static func isOn(_ bit: Int, in dip: DIP) -> Bool {
    let set = dip.checked & (1 << bit) != 0
    return bit == beeper ? set : !set
  }

  /// The DIP with one job turned on or off, everything else as read.
  static func setting(_ bit: Int, on: Bool, in dip: DIP) -> DIP {
    var result = dip
    let set = bit == beeper ? on : !on
    if set { result.checked |= UInt8(1 << bit) } else { result.checked &= ~UInt8(1 << bit) }
    return result
  }
}

/// The printer's values Home read with G80's read commands, for one printer.
public struct HomeReadings: Equatable, Sendable {
  /// The printer they were read from.
  public let key: DestinationKey
  /// The values, as G80's parameter parser applied them.
  public var values: Parameters
  /// The fields with a known value.
  public var fields: Set<Parameter>
  /// Each group's change count (``PrinterDispatch/changeCount(_:)``) just before it was read.
  public var changes: [SettingsGroup: UInt64]

  public init(key: DestinationKey, values: Parameters = Parameters(), fields: Set<Parameter> = [],
              changes: [SettingsGroup: UInt64] = [:]) {
    self.key = key
    self.values = values
    self.fields = fields
    self.changes = changes
  }

  /// Merge a read: the fields it answered replace the old values. `counts` are the change
  /// counts taken just before the read ran.
  mutating func merge(_ read: FieldsRead, counts: [SettingsGroup: UInt64]) {
    for field in read.fields { values.copy(field, from: read.values) }
    fields.formUnion(read.fields)
    fields.subtract(read.rejected)
    if !read.fields.isDisjoint(with: [.dip, .bits]) { changes[.dip] = counts[.dip] }
    if read.fields.contains(.beep) { changes[.cutBeep] = counts[.cutBeep] }
  }

  /// The group a request's packet carries whole, if any.
  static func group(of request: HomeRequest) -> SettingsGroup? {
    switch request {
    case .beeper, .chineseMode, .autoCut: return .dip
    case .cutBeep: return .cutBeep
    default: return nil
    }
  }

  public var ip: String? { fields.contains(.ip) ? values.ip : nil }
  public var gateway: String? { fields.contains(.gateway) ? values.gateway : nil }
  /// The software DIP switches, when the printer uses them and reported a baud.
  public var dip: DIP? {
    guard fields.contains(.dip), values.indices[.dip] == 0, fields.contains(.bits), values.dip.baud >= 0 else {
      return nil
    }
    return values.dip
  }
  /// The printer reads its hardware DIP switches, so software switches do not apply.
  public var hardwareDIP: Bool { fields.contains(.dip) && values.indices[.dip] == 1 }
  public var cutBeep: CutBeep? { fields.contains(.beep) ? values.beep : nil }
  public var codePage: CodePage? {
    guard fields.contains(.page), let i = values.indices[.page], CodePage.all.indices.contains(i) else { return nil }
    return CodePage.all[i]
  }
  public var widthIndex: Int? { fields.contains(.width) ? values.indices[.width] : nil }
  /// Density level 1…10.
  public var density: Int? { fields.contains(.density) ? values.indices[.density].map { $0 + 1 } : nil }

  /// The current on/off state of a switch control, if read.
  public func isOn(_ control: HomeControl) -> Bool? {
    switch control {
    case .beeper: return dip.map { HomeDIP.isOn(HomeDIP.beeper, in: $0) }
    case .chineseMode: return dip.map { HomeDIP.isOn(HomeDIP.prohibitChinese, in: $0) }
    case .autoCut: return dip.map { HomeDIP.isOn(HomeDIP.cutter, in: $0) }
    case .cutBeep: return cutBeep.flatMap { $0.enabled < 0 ? nil : $0.enabled == 1 }
    default: return nil
    }
  }
}

extension Parameters {
  /// Copy one field's value from `other`.
  mutating func copy(_ field: Parameter, from other: Parameters) {
    switch field {
    case .ip: ip = other.ip
    case .gateway: gateway = other.gateway
    case .mac: mac = other.mac
    case .bits: dip = other.dip
    case .beep: beep = other.beep
    default: indices[field] = other.indices[field]
    }
  }

  /// A read request for exactly these fields. The software switches follow the DIP mode
  /// read just before them, as in G80 Utility.
  static func request(_ fields: Set<Parameter>) -> Parameters {
    var request = Parameters()
    request.selected = fields.intersection(Parameter.selectable)
    request.indices = [:]
    return request
  }
}

/// The bytes of each Home request, from the tools' own builders. Each returns exactly what
/// the function named in `docs/home.md` returns.
public enum HomeCommands {
  /// The read request for every value Home shows (G039, G040, G048, G056, G058, G064–G066).
  public static let readAll: Set<Parameter> = [.ip, .gateway, .page, .density, .width, .dip, .beep]

  /// The fields a request's read-back reads.
  public static func readBack(_ request: HomeRequest) -> Set<Parameter>? {
    switch request {
    case .address: return [.ip, .gateway]
    case .beeper, .chineseMode, .autoCut: return [.dip]
    case .cutBeep: return [.beep]
    case .characterSet: return [.page]
    case .paperWidth: return [.width]
    case .density: return [.density]
    default: return nil
    }
  }

  // MARK: G80

  /// G80 packets and the confirmation summary, or the test command. `readings` supplies
  /// the values a packet carries unchanged (the other DIP switches, the beep count).
  public static func g80(_ request: HomeRequest, readings: HomeReadings?) throws -> G80Command {
    var values = Parameters()
    switch request {
    case .address(let ip, _, let gateway):
      // G067, G068: Parameters.write(.ip), Parameters.write(.gateway).
      guard (try? G80.ipv4(ip)) != nil else { throw HomeProblem.invalidAddress(ip) }
      guard (try? G80.ipv4(gateway)) != nil else { throw HomeProblem.invalidAddress(gateway) }
      values.ip = ip
      values.gateway = gateway
      let packets = [try values.write(.ip), try values.write(.gateway)]
      return .labeled(packets, detail: HomeText.addressDetail(ip: ip, mask: nil, gateway: gateway))
    case .beeper(let on), .chineseMode(let on), .autoCut(let on):
      // G097, G099, G096 through G103: DIP.packet with the other switches and baud as read.
      guard let dip = readings?.dip else { throw HomeProblem.readFirst }
      let bit = request.control == .beeper ? HomeDIP.beeper
        : request.control == .chineseMode ? HomeDIP.prohibitChinese : HomeDIP.cutter
      let written = HomeDIP.setting(bit, on: on, in: dip)
      return .labeled([try written.packet()], detail: HomeText.dipDetail(request.control, on: on, from: dip, to: written))
    case .cutBeep(let on):
      // G076–G078: CutBeep.packet with the duration and count as read.
      guard var beep = readings?.cutBeep, beep.duration >= 0, beep.count >= 0 else { throw HomeProblem.readFirst }
      let was = beep.enabled
      beep.enabled = on ? 1 : 0
      // The packet also carries the duration and count: shown as the printer receives them.
      let written = beep.written
      let state = { (value: Int) in L(value == 1 ? "On" : "Off") }
      let change = was == beep.enabled || was < 0 ? state(beep.enabled) : state(was) + " → " + state(beep.enabled)
      let detail = HomeText.detail(.cutBeep, change) + "\n"
        + [String(format: L("%@: %@"), L("Duration"), String(written.duration)),
           String(format: L("%@: %@"), L("Beep count"), String(written.count))].joined(separator: " · ")
      return .labeled([try beep.packet()], detail: detail)
    case .characterSet(let set):
      // G079: Parameter.page.setting(index) = CodePage.setting.
      guard let index = CodePage.all.firstIndex(where: { $0.id == set.codePage }) else { throw HomeProblem.notOffered }
      return .labeled([try Parameter.page.setting(index)], detail: HomeText.detail(.characterSet, L(set.id)))
    case .printSample(let set):
      // G027: G80.transfer of the sample text.
      return .send([try G80.transfer(HomeSample.text(for: set), hex: false, encoding: set.encoding)])
    case .paperWidth(let index):
      // G090: Parameter.width.setting(index).
      let packet = try Parameter.width.setting(index)
      return .labeled([packet], detail: HomeText.detail(.paperWidth, HomeOptions.widths(for: .g80)[index]))
    case .density(let level):
      // G088: Parameter.density.setting(level - 1).
      let packet = try Parameter.density.setting(level - 1)
      return .labeled([packet], detail: HomeText.detail(.density, String(level)))
    case .testPage: return .send([PrinterTest.short.packet])  // G129
    case .cut: return .cuts("1")  // G132
    case .drawer: return .send([PrinterTest.drawer.packet])  // G134
    case .dhcp: throw HomeProblem.notOffered
    }
  }

  // MARK: POS Printer Test

  /// POS steps and the confirmation summary.
  public static func pos(_ request: HomeRequest) throws -> (steps: [POSStep], detail: String?) {
    switch request {
    case .address(let ip, let mask, let gateway):
      // Row 131: NetSettings.setAddressCommand.
      var canonical: [String] = []
      for text in [ip, mask, gateway] {
        guard let address = IPv4Octets(text) else { throw HomeProblem.invalidAddress(text) }
        canonical.append(address.description)
      }
      var net = NetSettings()
      net.ip = canonical[0]
      net.mask = canonical[1]
      net.gateway = canonical[2]
      // The summary shows the addresses as the bytes carry them.
      return ([POSStep(try net.setAddressCommand())],
              HomeText.addressDetail(ip: canonical[0], mask: canonical[1], gateway: canonical[2]))
    case .dhcp(let on):
      // Rows 14, 15: POSCommand.dhcp(enabled:), with the fallback it always carries.
      let data = POSCommand.dhcp(enabled: on)
      return ([POSStep(data)], HomeText.dhcpDetail(on: on, fallback: data))
    case .beeper(let on):
      return ([POSStep(POSCommand.buzzer(on: on))], HomeText.switchDetail(.beeper, on: on))  // Row 55
    case .cutBeep(let on):
      return ([POSStep(POSCommand.cutWithBeep(on: on))], HomeText.switchDetail(.cutBeep, on: on))  // Row 65
    case .characterSet(let set):
      // Row 56: POSCommand.setPrinterCodePage.
      guard let page = PrinterCodePage.all.first(where: { $0.number == set.codePage }) else { throw HomeProblem.notOffered }
      return ([POSStep(POSCommand.setPrinterCodePage(page))], HomeText.detail(.characterSet, L(set.id)))
    case .printSample(let set):
      // Row 16: the main window's Print, with the sample as the content.
      let payload = try ContentBuffer(text: HomeSample.text(for: set)).payload(encoding: set.encoding)
      let sends = try PrintJobBuilder.job(payload: payload, copies: 1, numbered: false, timestamp: nil, encoding: set.encoding)
      return (sends.steps, nil)
    case .paperWidth(let index):
      let step = POSStep(try POSCommand.paperWidth(index: index))  // Row 66
      return ([step], HomeText.detail(.paperWidth, HomeOptions.widths(for: .pos)[index]))
    case .density(let level):
      return ([POSStep(try POSCommand.density(level: level))], HomeText.detail(.density, String(level)))  // Row 68
    case .testPage: return ([POSStep(POSCommand.selfTest)], nil)  // Row 31
    case .cut: return ([POSStep(POSCommand.cutPaper)], nil)  // Row 27
    case .drawer: return ([POSStep(POSCommand.openCashDrawer)], nil)  // Row 28
    case .chineseMode, .autoCut: throw HomeProblem.notOffered
    }
  }
}

/// The accents sample (`Characters.txt`).
public enum HomeSample {
  /// The bundled sample, with every character the set cannot print shown as “?”, as POS
  /// Printer Test's Print does.
  public static func text(for set: HomeCharacterSet) throws -> String {
    guard let url = POSSamples.textSamples.first(where: { $0.name == "Characters" })?.url else {
      throw POSError.fileMissing("Characters.txt")
    }
    let text = try String(contentsOf: url, encoding: .utf8)
    return String(text.map { character in
      (try? set.encoding.encode(String(character), unmappable: .fail)) == nil ? "?" : character
    })
  }
}

/// Texts Home builds from values.
enum HomeText {
  static func detail(_ control: HomeControl, _ value: String) -> String {
    String(format: L("%@: %@"), L(control.summaryTitle), value)
  }

  static func switchDetail(_ control: HomeControl, on: Bool) -> String {
    detail(control, L(on ? "On" : "Off"))
  }

  /// A software DIP write: the change, then everything the packet carries, the baud and
  /// every switch, with the one that changes marked.
  static func dipDetail(_ control: HomeControl, on: Bool, from old: DIP, to new: DIP) -> String {
    var lines = [switchDetail(control, on: on), String(format: L("%@: %@"), L("Baud"), String(DIP.bauds[new.baud]))]
    for (bit, item) in DIP.switches.enumerated() {
      let label = { (dip: DIP) in L(dip.checked & (1 << bit) != 0 ? item.on : item.off) }
      let value = label(old) == label(new) ? label(new) : label(old) + " → " + label(new)
      lines.append(String(format: L("%@: %@"), L(item.name), value))
    }
    return lines.joined(separator: "\n")
  }

  static func addressDetail(ip: String, mask: String?, gateway: String) -> String {
    var lines = [String(format: L("%@: %@"), L("IP Address"), ip)]
    if let mask { lines.append(String(format: L("%@: %@"), L("Subnet Mask"), mask)) }
    lines.append(String(format: L("%@: %@"), L("Gateway"), gateway))
    lines.append(String(format: L("Afterwards the printer answers at %@."), ip))
    return lines.joined(separator: "\n")
  }

  /// DHCP's summary, with the fallback address read from the very bytes sent.
  static func dhcpDetail(on: Bool, fallback data: Data) -> String {
    let bytes = Array(data.suffix(12))
    let addresses = stride(from: 0, to: 12, by: 4).map { i in bytes[i..<(i + 4)].map(String.init).joined(separator: ".") }
    var lines = [detail(.dhcp, L(on ? "On" : "Off")), String(format: L("Fallback: %@"), addresses.joined(separator: " · "))]
    if on { lines.append(L("Afterwards the printer may get another address. Use Find to see it.")) }
    return lines.joined(separator: "\n")
  }
}
