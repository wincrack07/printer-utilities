import Foundation
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore

/// The printer the bar selects, as Home shows it.
public struct HomePrinter: Equatable, Sendable {
  /// What operations are accepted for.
  public let key: DestinationKey
  /// Product name, host or port.
  public let name: String
  /// How it is connected.
  public let kind: TransportKind
  /// Stable text that identifies this printer across launches, for the remembered family.
  public let identity: String
  /// The tool suggestion from its USB descriptors; nil when the app cannot tell.
  public let suggested: Tool?
}

/// A card's result line.
public struct HomeMessage: Equatable, Sendable {
  public let text: String
  public let failed: Bool

  public static func success(_ text: String) -> HomeMessage { HomeMessage(text: text, failed: false) }
  public static func failure(_ text: String) -> HomeMessage { HomeMessage(text: text, failed: true) }
}

/// A Home request accepted for one printer: the write, and the read that checks it, both
/// fixed when the button is clicked or its confirmation opens. The confirmation shows the
/// write's own detail and printer.
public struct HomeOperation: PrinterConfirmable, Sendable, Identifiable {
  /// What was asked.
  public let request: HomeRequest
  /// The write.
  public let operation: PrinterOperation
  /// The read-back, accepted with the write for the same printer.
  public let readBack: PrinterOperation?
  /// A new network address the bar follows once the printer received it.
  public let follow: String?
  /// The printer's identity when it was accepted.
  let identity: String

  public var id: UInt64 { operation.id }
  public var confirmationDetail: String? { operation.confirmationDetail }
  public var confirmationDestination: String? { operation.confirmationDestination }
}

/// Home: the everyday jobs for the printer the bar selects, built only from the two tools'
/// existing commands (see `docs/home.md`).
///
/// Home sends nothing by itself. Reads run only when the user clicks Read; every write is a
/// ``PrinterOperation`` accepted through ``PrinterDispatch`` and run by the G80 or POS tool
/// model, so the gate, the locks and the destination check apply unchanged.
@MainActor public final class HomeModel: ObservableObject {
  private unowned let app: AppModel
  private let defaults: UserDefaults
  private let datagrams: @Sendable (IPv4Interface?) -> DatagramExchange
  /// Values read from the printer, for the printer they were read from.
  @Published public private(set) var readings: HomeReadings?
  /// Each card's last result.
  @Published public private(set) var messages: [HomeJob: HomeMessage] = [:]
  /// The header's last result (Read, Find).
  @Published public private(set) var status: HomeMessage?
  /// Cards with work in flight.
  @Published public private(set) var running: Set<HomeJob> = []
  @Published public private(set) var reading = false
  /// Printers that answered Find.
  @Published public private(set) var found: [AutoIPDevice] = []
  @Published public private(set) var searching = false
  /// The family chosen for each printer identity.
  @Published private var families: [String: String]

  /// The defaults key of the remembered families.
  public static let familiesKey = "HomePrinterFamilies"

  init(app: AppModel, defaults: UserDefaults, datagrams: @escaping @Sendable (IPv4Interface?) -> DatagramExchange) {
    self.app = app
    self.defaults = defaults
    self.datagrams = datagrams
    families = defaults.dictionary(forKey: Self.familiesKey) as? [String: String] ?? [:]
  }

  // MARK: The printer

  /// The printer the bar selects, or nil when none is usable.
  public var printer: HomePrinter? {
    let key = app.dispatch.currentKey
    switch key.address {
    case .usb(let usb)?:
      let ids = String(format: "%04X:%04X", usb.vendorID, usb.productID)
      let serial = usb.serialNumber.flatMap { $0.isEmpty ? nil : $0 }
      return HomePrinter(key: key, name: usb.product ?? ids, kind: .usb,
                         identity: "usb:" + ids + ":" + (serial ?? usb.id),
                         suggested: ToolSuggestion.tool(for: usb))
    case .network(let host)?:
      guard IPv4Octets(host) != nil else { return nil }
      return HomePrinter(key: key, name: host, kind: .tcp, identity: "tcp:" + host, suggested: nil)
    case .serial(let path, _)?:
      return HomePrinter(key: key, name: (path as NSString).lastPathComponent, kind: .serial, identity: "serial:" + path,
                         suggested: nil)
    default:
      return nil
    }
  }

  /// The command set Home uses for the printer: the one chosen for it, else the tool
  /// suggestion. Nil means the app cannot tell and asks.
  public var family: Tool? {
    guard let printer else { return nil }
    if let chosen = families[printer.identity].flatMap(Tool.init(rawValue:)) { return chosen }
    return printer.suggested
  }

  /// Remember the command set for the printer selected now.
  public func setFamily(_ family: Tool) {
    guard let printer else { return }
    guard families[printer.identity] != family.rawValue else { return }
    families[printer.identity] = family.rawValue
    defaults.set(families, forKey: Self.familiesKey)
    readings = nil
    messages = [:]
  }

  /// The controls the family has commands for.
  public var offered: [HomeControl] {
    family.map { HomeControl.offered(for: $0, model: app.pos.settings.model) } ?? []
  }

  /// The cards shown: those with at least one control.
  public var jobs: [HomeJob] {
    let controls = offered
    return HomeJob.allCases.filter { job in controls.contains { $0.job == job } }
  }

  public func offers(_ control: HomeControl) -> Bool { offered.contains(control) }

  /// Readings of the printer selected now.
  public var current: HomeReadings? {
    guard let readings, readings.key == app.dispatch.currentKey else { return nil }
    return readings
  }

  /// Whether a Home write or read may start: nothing else holds or waits for the printer.
  public var idle: Bool { !app.targetLocked && !reading && running.isEmpty }

  /// The bar may point at another printer: what was read or reported belongs to the old one.
  func destinationMayHaveChanged() {
    guard let readings, readings.key != app.dispatch.currentKey else { return }
    self.readings = nil
    messages = [:]
    status = nil
  }

  // MARK: Values

  /// The current value of a control, as read from the printer.
  public func value(_ control: HomeControl) -> String? {
    guard family == .g80, let readings = current else { return nil }
    switch control {
    case .address: return readings.ip
    case .beeper, .cutBeep, .chineseMode, .autoCut:
      if readings.hardwareDIP && control != .cutBeep { return L("DIP switches") }
      return readings.isOn(control).map { L($0 ? "On" : "Off") }
    case .characterSet:
      return readings.codePage.map { page in HomeCharacterSet.forCodePage(page.id).map { L($0.id) } ?? page.label }
    case .paperWidth: return readings.widthIndex.map { HomeOptions.widths(for: .g80)[$0] }
    case .density: return readings.density.map(String.init)
    default: return nil
    }
  }

  /// The on/off state read for a switch control.
  public func isOn(_ control: HomeControl) -> Bool? { family == .g80 ? current?.isOn(control) : nil }

  /// Whether the printer reads its hardware DIP switches, so Home cannot change `control`.
  public func setByHardwareSwitches(_ control: HomeControl) -> Bool {
    family == .g80 && [.beeper, .chineseMode, .autoCut].contains(control) && current?.hardwareDIP == true
  }

  /// The character set read, when Home offers it.
  public var characterSet: HomeCharacterSet? {
    family == .g80 ? current?.codePage.flatMap { HomeCharacterSet.forCodePage($0.id) } : nil
  }

  // MARK: Reading

  /// Read every value Home shows, with G80's read commands. Only the G80 family reads;
  /// POS Printer Test has no read commands.
  public func readSettings() async {
    guard family == .g80, idle else { return }
    status = nil
    let operation: PrinterOperation
    do { operation = try accept(.g80(.readFields(Parameters.request(HomeCommands.readAll))), detail: nil) } catch {
      status = .failure(Self.message(for: error))
      return
    }
    reading = true
    defer { reading = false }
    if let error = await app.g80.outcome(of: operation) {
      status = .failure(Self.message(for: error))
      return
    }
    merge(for: operation)
    if let read = app.g80.fieldsRead, !read.rejected.isEmpty {
      status = .failure(L("Some values were not understood. Check that the printer type is right."))
    }
  }

  private func merge(for operation: PrinterOperation) {
    guard let read = app.g80.fieldsRead, read.key == operation.key, read.key == app.dispatch.currentKey else { return }
    var updated = current ?? HomeReadings(key: read.key)
    updated.merge(read)
    readings = updated
  }

  // MARK: Writing

  /// Accept a request for the printer selected now: the bytes, the summary and the printer
  /// are fixed here. Nil, with the reason on the card, when it cannot be built.
  public func prepare(_ request: HomeRequest) -> HomeOperation? {
    let job = request.control.job
    do {
      guard let family, offers(request.control) else { throw HomeProblem.notOffered }
      guard idle else { throw Model.Busy() }
      let key = app.dispatch.currentKey
      let follow: String?
      if case .address(let ip, _, _) = request, key.kind == .tcp { follow = IPv4Octets(ip)?.description ?? ip } else {
        follow = nil
      }
      switch family {
      case .g80:
        let command = try HomeCommands.g80(request, readings: current)
        let write = try accept(.g80(command), detail: command.detail)
        var readBack: PrinterOperation?
        // After a new network address the old one no longer answers: nothing is read back.
        if follow == nil, let fields = HomeCommands.readBack(request) {
          readBack = try accept(.g80(.readFields(Parameters.request(fields))), detail: nil)
        }
        return HomeOperation(request: request, operation: write, readBack: readBack, follow: follow,
                             identity: printer?.identity ?? "")
      case .pos:
        let (steps, detail) = try HomeCommands.pos(request)
        let effect: POSEffect = follow.flatMap(IPv4Octets.init).map(POSEffect.printerIP) ?? .none
        let payload = POSPayload(steps: steps, success: nil, effect: effect)
        let write = try app.dispatch.acceptSelected(.pos(payload), owner: .pos, detail: detail,
                                                    route: app.dispatch.posRoute)
        return HomeOperation(request: request, operation: write, readBack: nil, follow: follow,
                             identity: printer?.identity ?? "")
      }
    } catch {
      messages[job] = .failure(Self.message(for: error))
      return nil
    }
  }

  private func accept(_ command: PrinterCommand, detail: String?) throws -> PrinterOperation {
    try app.dispatch.acceptSelected(command, owner: .g80, detail: detail, route: app.dispatch.g80Route)
  }

  /// Run an accepted request, then read the value back when the family can, and report.
  public func run(_ home: HomeOperation) async {
    let job = home.request.control.job
    running.insert(job)
    defer { running.remove(job) }
    messages[job] = nil
    let failure: Error?
    switch home.operation.command {
    case .g80:
      failure = await app.g80.outcome(of: home.operation)
    default:
      do {
        try await app.pos.attempt(home.operation)
        failure = nil
      } catch {
        failure = error
      }
    }
    if let failure {
      messages[job] = .failure(Self.message(for: failure))
      return
    }
    if let ip = home.follow {
      // The printer now answers at the new address: the bar follows, as Set New IP does,
      // and the printer keeps the command set chosen for it.
      if let family = families[home.identity] {
        families["tcp:" + ip] = family
        defaults.set(families, forKey: Self.familiesKey)
      }
      if app.pos.settings.printerIP != ip { app.pos.settings.printerIP = ip }
      messages[job] = .success(String(format: L("Sent. Now using %@."), ip))
      return
    }
    guard let readBack = home.readBack else {
      messages[job] = .success(home.request.control.changesSetting
                               ? L("Sent. This printer cannot report the setting back.") : L("Sent."))
      return
    }
    if let error = await app.g80.outcome(of: readBack) {
      messages[job] = .failure(L("Sent, but reading it back failed.") + " " + Self.message(for: error))
      return
    }
    merge(for: readBack)
    let control = home.request.control
    let reported = value(control) ?? "—"
    messages[job] = confirms(home.request)
      ? .success(String(format: L("Saved. The printer reports %@."), reported))
      : .failure(String(format: L("Sent, but the printer still reports %@. Turn it off and on, then read again."), reported))
  }

  /// Whether the readings show the value the request wrote.
  private func confirms(_ request: HomeRequest) -> Bool {
    guard let readings = current else { return false }
    switch request {
    case .address(let ip, _, let gateway): return readings.ip == ip && readings.gateway == gateway
    case .beeper(let on), .cutBeep(let on), .chineseMode(let on), .autoCut(let on):
      return readings.isOn(request.control) == on
    case .characterSet(let set): return readings.codePage?.id == set.codePage
    case .paperWidth(let index): return readings.widthIndex == index
    case .density(let level): return readings.density == level
    default: return true
    }
  }

  /// Test actions: accepted and sent on one click.
  public func send(_ request: HomeRequest) async {
    guard !request.control.changesSetting, let operation = prepare(request) else { return }
    await run(operation)
  }

  // MARK: Checking a network printer

  @Published public private(set) var checking = false

  /// Whether a printer answers at the network address (POS Printer Test's Connect): opens
  /// and closes a TCP connection, writes nothing.
  public func checkConnection() async {
    guard let printer, printer.kind == .tcp, !checking else { return }
    checking = true
    defer { checking = false }
    status = nil
    // connectTest routes the address in its canonical form.
    let ok = await app.dispatch.connectTest(host: printer.name, timeout: .seconds(app.pos.settings.connectTimeout))
    guard app.dispatch.currentKey == printer.key else { return }
    status = ok ? .success(String(format: L("A printer answers at %@."), printer.name))
      : .failure(String(format: L("Nothing answers at %@. Check the address and that the printer is on."), printer.name))
  }

  // MARK: Finding printers

  /// Search the local network (Auto Set IP's search). Only when the user clicks Find.
  public func find() async {
    guard !searching else { return }
    searching = true
    defer { searching = false }
    found = []
    status = nil
    do {
      // The interface chosen now; refused when it is chosen but gone, never unbound instead.
      let interface = try app.pos.chosenInterface()
      found = try await AutoIP.search(exchange: datagrams(interface))
      if found.isEmpty { status = .failure(L("No printer answered. Check that it is on and on this network.")) }
    } catch {
      status = .failure(Self.message(for: error))
    }
  }

  /// Use a printer Find listed: the bar switches to the network and its address.
  public func use(_ device: AutoIPDevice) {
    let ip = device.ip.description
    guard app.setKind(.tcp), app.updateSettings({ $0.printerIP = ip }) else {
      status = .failure(Self.message(for: Model.Busy()))
      return
    }
    status = nil
  }

  // MARK: Messages

  /// A failure in plain language, with what to try.
  public nonisolated static func message(for error: Error) -> String {
    let retry = L("Check that the printer is on and connected, then try again.")
    switch error {
    case HomeProblem.readFirst: return L("Read the printer's settings first.")
    case HomeProblem.invalidAddress(let text): return String(format: L("“%@” is not a valid IPv4 address."), text)
    case HomeProblem.notOffered: return L("This printer has no command for this.")
    case OperationRefused.noPrinter, G80Error.target: return L("No printer is selected. Choose one in the bar above.")
    case OperationRefused.destinationChanged, OperationRefused.windowClosed:
      return L("The printer changed before this was sent. Nothing was sent. Try again.")
    case is Model.DestinationChanged: return L("The printer changed before it answered. Read again.")
    case is Model.Busy: return L("Another task is using the printer. Try again when it finishes.")
    case let error as GateBusyError: return MainActor.assumeIsolated { GateText.refusal(error) }
    case G80Error.reply: return L("The printer did not answer as expected. Check that the printer type is right.")
    case G80Error.busy: return L("The printer is busy. Wait a moment and try again.")
    case let error as TransportError:
      if case .cancelled = error { return error.userMessage }
      return error.recoverySuggestion == nil ? (error.errorDescription ?? "") + " " + retry : error.userMessage
    default: return POSAppModel.message(for: error)
    }
  }
}
