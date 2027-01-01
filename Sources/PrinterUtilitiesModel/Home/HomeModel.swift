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
  /// A new network address the bar follows once the printer answers there.
  public let follow: String?
  /// The printer's identity when it was accepted.
  let identity: String
  /// The command set it was built with.
  let family: Tool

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
  /// The control each card's last result belongs to, so it shows under that control's row.
  @Published public private(set) var messageSources: [HomeJob: HomeControl] = [:]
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
  /// What the user typed or chose, for the printer and family in ``formOwner``.
  @Published public var form = HomeForm()
  private var formOwner: FormOwner?
  /// Weak identities (a network address, a serial port, a USB printer without a serial
  /// number) whose remembered family applies: the printer the app was launched with, one
  /// the user chose a family for, or the address a printer was followed to.
  @Published private var settled: Set<String> = []
  /// The printer IP and serial port last seen: changing either forgets what was settled for it.
  private var lastHost: String
  private var lastSerialPath: String
  /// The USB location the app was launched with, until the first USB printer resolves.
  private var launchUSB: String?
  /// How often, and how far apart, a G80 is asked at its new address.
  var verifyAttempts = 3
  var verifyDelay: Duration = .seconds(1)

  private struct FormOwner: Equatable {
    let key: DestinationKey
    let family: Tool?
  }

  /// The defaults key of the remembered families.
  public static let familiesKey = "HomePrinterFamilies"

  init(app: AppModel, defaults: UserDefaults, datagrams: @escaping @Sendable (IPv4Interface?) -> DatagramExchange) {
    self.app = app
    self.defaults = defaults
    self.datagrams = datagrams
    families = defaults.dictionary(forKey: Self.familiesKey) as? [String: String] ?? [:]
    let settings = app.pos.settings
    lastHost = settings.printerIP
    lastSerialPath = settings.serialPath
    switch settings.port {
    case .net: settled.insert("tcp:" + settings.printerIP)
    case .com: settled.insert("serial:" + settings.serialPath)
    case .usb: launchUSB = settings.usbLocation
    }
    formOwner = FormOwner(key: app.dispatch.currentKey, family: family)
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
  /// suggestion. A choice remembered for a weak identity applies only once it is settled,
  /// since another printer may now answer there. Nil means the app cannot tell and asks.
  public var family: Tool? {
    guard let printer else { return nil }
    guard let chosen = families[printer.identity].flatMap(Tool.init(rawValue:)) else { return printer.suggested }
    guard let token = Self.token(printer) else { return chosen }
    return settled.contains(token) ? chosen : nil
  }

  /// What a weak identity resolves to exactly: the address, the port, or the USB attach.
  /// Nil for a USB printer with a serial number, which tells printers apart by itself.
  private static func token(_ printer: HomePrinter) -> String? {
    guard case .usb(let usb)? = printer.key.address else { return printer.identity }
    if let serial = usb.serialNumber, !serial.isEmpty { return nil }
    return printer.identity + "#" + String(describing: usb.sessionID) + "/" + String(describing: usb.registryEntryID)
  }

  /// Remember the command set for the printer selected now.
  public func setFamily(_ family: Tool) {
    guard let printer else { return }
    if let token = Self.token(printer) { settled.insert(token) }
    if families[printer.identity] != family.rawValue {
      families[printer.identity] = family.rawValue
      defaults.set(families, forKey: Self.familiesKey)
      readings = nil
      clearMessages()
    }
    syncForm()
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

  /// The bar may point at another printer: what was read, reported or typed belongs to the
  /// old one, and a new address or port may be another printer.
  func destinationMayHaveChanged() {
    let settings = app.pos.settings
    if settings.printerIP != lastHost {
      lastHost = settings.printerIP
      settled = settled.filter { !$0.hasPrefix("tcp:") || $0 == "tcp:" + lastHost }
    }
    if settings.serialPath != lastSerialPath {
      lastSerialPath = settings.serialPath
      settled = settled.filter { !$0.hasPrefix("serial:") || $0 == "serial:" + lastSerialPath }
    }
    let key = app.dispatch.currentKey
    if let location = launchUSB {
      if key.kind != .usb {
        launchUSB = nil
      } else if case .usb(let usb)? = key.address {
        launchUSB = nil
        if location.isEmpty || usb.id == location, let printer, let token = Self.token(printer) { settled.insert(token) }
      }
    }
    syncForm()
    guard let readings, readings.key != key else { return }
    self.readings = nil
    clearMessages()
    status = nil
  }

  /// Start the form over when the printer or its family changes.
  private func syncForm() {
    let owner = FormOwner(key: app.dispatch.currentKey, family: family)
    guard owner != formOwner else { return }
    formOwner = owner
    form = HomeForm()
  }

  // MARK: Choices

  /// The on/off choice shown for a switch: the one made, else the value read.
  public func choice(_ control: HomeControl) -> Bool? { form.switches[control] ?? isOn(control) }

  /// The character set shown: the one chosen, else the one read. Nil when neither is known.
  public var characterSetChoice: HomeCharacterSet? { form.characterSet ?? characterSet }

  /// The set the characters sample is printed in: the one shown, else the first.
  public var sampleCharacterSet: HomeCharacterSet { characterSetChoice ?? HomeCharacterSet.all[0] }

  /// The paper width shown, an index into ``HomeOptions/widths(for:)``: the one chosen,
  /// else the one read. Nil when neither is known.
  public var widthChoice: Int? {
    let widths = HomeOptions.widths(for: family ?? .pos)
    if let index = form.widthIndex, widths.indices.contains(index) { return index }
    return value(.paperWidth).flatMap(widths.firstIndex)
  }

  /// The density shown: the one chosen, else the one read, within the family's range. Nil
  /// when neither is known.
  public var densityChoice: Int? {
    let levels = HomeOptions.densities(for: family ?? .pos)
    guard let level = form.density ?? value(.density).flatMap(Int.init) else { return nil }
    return min(max(level, levels.lowerBound), levels.upperBound)
  }

  /// The request a setting's row shows: the choice made, else the value read. Nil when
  /// nothing is chosen or known.
  public func request(_ control: HomeControl) -> HomeRequest? {
    switch control {
    case .address: return .address(ip: form.ip, mask: form.mask, gateway: form.gateway)
    case .dhcp: return form.dhcp.map(HomeRequest.dhcp)
    case .beeper: return choice(control).map(HomeRequest.beeper)
    case .cutBeep: return choice(control).map(HomeRequest.cutBeep)
    case .chineseMode: return choice(control).map(HomeRequest.chineseMode)
    case .autoCut: return choice(control).map(HomeRequest.autoCut)
    case .characterSet: return characterSetChoice.map(HomeRequest.characterSet)
    case .paperWidth: return widthChoice.map(HomeRequest.paperWidth)
    case .density: return densityChoice.map(HomeRequest.density)
    default: return nil
    }
  }

  /// What the printer is known to hold for a setting: read from it (G80), or sent to it
  /// from this form (a POS printer cannot report it). Nil when unknown.
  public func known(_ control: HomeControl) -> HomeRequest? {
    guard let family else { return nil }
    if family == .pos { return form.sent[control] }
    guard let readings = current else { return nil }
    switch control {
    case .address:
      guard let ip = readings.ip, let gateway = readings.gateway else { return nil }
      return .address(ip: ip, mask: "", gateway: gateway)
    case .beeper: return readings.isOn(control).map(HomeRequest.beeper)
    case .cutBeep: return readings.isOn(control).map(HomeRequest.cutBeep)
    case .chineseMode: return readings.isOn(control).map(HomeRequest.chineseMode)
    case .autoCut: return readings.isOn(control).map(HomeRequest.autoCut)
    case .characterSet: return characterSet.map(HomeRequest.characterSet)
    case .paperWidth: return readings.widthIndex.map(HomeRequest.paperWidth)
    case .density: return readings.density.map(HomeRequest.density)
    default: return nil
    }
  }

  /// Whether a setting's current value must be read before it can be shown or changed:
  /// a G80 value not read yet. The address is typed, so it never waits.
  public func awaitsRead(_ control: HomeControl) -> Bool {
    family == .g80 && control != .address && control.readable(by: .g80) && value(control) == nil
  }

  /// Whether a setting's row holds a change to send: something chosen or typed that differs
  /// from what the printer is known to hold. Only then is its Set button shown (Change
  /// address is always shown, and enabled only then).
  public func pending(_ control: HomeControl) -> Bool {
    guard let family, control.changesSetting, offers(control), !awaitsRead(control),
          !setByHardwareSwitches(control), let request = request(control) else { return false }
    guard case .address(let ip, let mask, let gateway) = request else { return request != known(control) }
    let typed = (family == .g80 ? [ip, gateway] : [ip, mask, gateway]).map { IPv4Octets($0)?.description }
    guard !typed.contains(nil) else { return false }
    guard case .address(let knownIP, let knownMask, let knownGateway)? = known(control) else { return true }
    let held = (family == .g80 ? [knownIP, knownGateway] : [knownIP, knownMask, knownGateway])
      .map { IPv4Octets($0)?.description }
    return typed != held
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
    let counts = changeCounts()
    if let error = await app.g80.outcome(of: operation) {
      status = .failure(Self.message(for: error))
      return
    }
    merge(for: operation, counts: counts)
    if let read = app.g80.fieldsRead, !read.rejected.isEmpty {
      status = .failure(L("Some values were not understood. Check that the printer type is right."))
    }
  }

  /// Each group's change count now, taken just before a read runs: a write admitted after
  /// this makes the values read stale.
  private func changeCounts() -> [SettingsGroup: UInt64] {
    Dictionary(uniqueKeysWithValues: SettingsGroup.allCases.map { ($0, app.dispatch.changeCount($0)) })
  }

  private func merge(for operation: PrinterOperation, counts: [SettingsGroup: UInt64]) {
    guard let read = app.g80.fieldsRead, read.key == operation.key, read.key == app.dispatch.currentKey else { return }
    let shown = HomeControl.allCases.map(value)
    var updated = current ?? HomeReadings(key: read.key)
    updated.merge(read, counts: counts)
    readings = updated
    // A choice for a value that changed gives way to the new reading.
    for (control, before) in zip(HomeControl.allCases, shown) where value(control) != before { form.clear(control) }
    if form.ip.isEmpty, let ip = updated.ip { form.ip = ip }
    if form.gateway.isEmpty, let gateway = updated.gateway { form.gateway = gateway }
  }

  /// Whether no write may have changed a group since it was read.
  private func fresh(_ group: SettingsGroup) -> Bool {
    current?.changes[group] == app.dispatch.changeCount(group)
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
        // A packet that carries a whole group is built from a reading no write could have changed.
        var basedOn: [SettingsGroup: UInt64] = [:]
        if let group = HomeReadings.group(of: request) {
          guard fresh(group), let count = current?.changes[group] else { throw HomeProblem.readAgain }
          basedOn[group] = count
        }
        // The verification at a new address is a later stage: it is covered from now.
        let later = follow.map { [PrinterDestination.tcp(host: $0, port: 9100, connectTimeout: .seconds(2))] } ?? []
        let write = try accept(.g80(command), detail: command.detail, basedOn: basedOn, covers: later)
        var readBack: PrinterOperation?
        // After a new network address the old one no longer answers: nothing is read back.
        if follow == nil, let fields = HomeCommands.readBack(request) {
          readBack = try accept(.g80(.readFields(Parameters.request(fields))), detail: nil)
        }
        return HomeOperation(request: request, operation: write, readBack: readBack, follow: follow,
                             identity: printer?.identity ?? "", family: family)
      case .pos:
        let (steps, detail) = try HomeCommands.pos(request)
        // The bar follows a new address only once the printer answers there (``run(_:)``).
        let payload = POSPayload(steps: steps, success: nil, effect: .none)
        let write = try app.dispatch.acceptSelected(.pos(payload), owner: .pos, detail: detail,
                                                    route: app.dispatch.posRoute)
        return HomeOperation(request: request, operation: write, readBack: nil, follow: follow,
                             identity: printer?.identity ?? "", family: family)
      }
    } catch {
      report(.failure(Self.message(for: error)), for: request.control)
      return nil
    }
  }

  private func accept(_ command: PrinterCommand, detail: String?, basedOn: [SettingsGroup: UInt64] = [:],
                      covers: [PrinterDestination] = []) throws -> PrinterOperation
  {
    try app.dispatch.acceptSelected(command, owner: .g80, detail: detail, basedOn: basedOn, covers: covers,
                                    route: app.dispatch.g80Route)
  }

  /// Run an accepted request, then read the value back when the family can, and report.
  public func run(_ home: HomeOperation) async {
    let job = home.request.control.job
    let control = home.request.control
    running.insert(job)
    defer { running.remove(job) }
    report(nil, for: control)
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
      report(.failure(Self.message(for: failure)), for: control)
      return
    }
    if let ip = home.follow {
      var old = ""
      if case .network(let host)? = home.operation.key?.address { old = host }
      let answered = await answers(at: ip, after: home)
      // The bar or the window moved on while the new address was checked: the newer choice
      // stays, and nothing else (the bar, the remembered family) changes.
      guard home.operation.session == app.dispatch.session, !app.dispatch.closing,
            app.dispatch.currentKey == home.operation.key else {
        report(.failure(L("Sent. The printer selection changed meanwhile: nothing else was changed.")), for: control)
        return
      }
      guard answered else {
        report(.failure(String(
          format: L("Sent, but the printer did not answer at %1$@. Still using %2$@. Turn it off and on, then use Find."),
          ip, old)), for: control)
        return
      }
      // The printer answers at the new address: the bar follows, and the printer keeps its
      // command set there, unless another printer's choice is remembered for that address.
      let identity = "tcp:" + ip
      switch families[identity] {
      case nil:
        families[identity] = home.family.rawValue
        defaults.set(families, forKey: Self.familiesKey)
        settled.insert(identity)
      case home.family.rawValue?:
        settled.insert(identity)
      default:
        break
      }
      if app.pos.settings.printerIP != ip { app.pos.settings.printerIP = ip }
      report(.success(String(format: L("Sent. Now using %@."), ip)), for: control)
      return
    }
    guard let readBack = home.readBack else {
      // A POS printer cannot report a setting back: what was sent is what the row then shows.
      if control.changesSetting { form.sent[control] = home.request }
      report(.success(control.changesSetting
                      ? L("Sent. This printer cannot report the setting back.") : L("Sent.")), for: control)
      return
    }
    let counts = changeCounts()
    if let error = await app.g80.outcome(of: readBack) {
      report(.failure(L("Sent, but reading it back failed.") + " " + Self.message(for: error)), for: control)
      return
    }
    merge(for: readBack, counts: counts)
    let reported = value(control) ?? "—"
    report(confirms(home.request)
      ? .success(String(format: L("Saved. The printer reports %@."), reported))
      : .failure(String(format: L("Sent, but the printer still reports %@. Turn it off and on, then read again."), reported)),
           for: control)
  }

  /// Show a result under the row of the control it belongs to.
  private func report(_ message: HomeMessage?, for control: HomeControl) {
    messages[control.job] = message
    messageSources[control.job] = control
  }

  private func clearMessages() {
    messages = [:]
    messageSources = [:]
  }

  /// Hide a card's result once it was seen, unless a newer one replaced it.
  public func dismiss(_ message: HomeMessage, for job: HomeJob) {
    if messages[job] == message { messages[job] = nil }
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

  /// Whether the printer answers at the address it was just sent, before the bar follows:
  /// a G80 must report that address there; a POS printer must accept a connection.
  private func answers(at ip: String, after home: HomeOperation) async -> Bool {
    switch home.family {
    case .pos:
      return await app.dispatch.connectTest(host: ip, timeout: .seconds(app.pos.settings.connectTimeout))
    case .g80:
      guard let verify = try? app.dispatch.acceptExplicit(
        .g80(.verifyAddress(ip)), owner: .g80, destination: .tcp(host: ip, port: 9100, connectTimeout: .seconds(2)),
        name: ip, detail: nil, accepted: home.operation.accepted, since: home.operation.session,
        epoch: home.operation.epoch)
      else { return false }
      for attempt in 1...max(1, verifyAttempts) {
        let failure = await app.g80.outcome(of: verify)
        guard let failure else { return true }
        // It answered with another address, or the bar moved: asking again cannot help.
        if case HomeProblem.addressNotConfirmed = failure { return false }
        if failure is OperationRefused { return false }
        if attempt < verifyAttempts { try? await Task.sleep(for: verifyDelay) }
      }
      return false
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
    case HomeProblem.readAgain: return L("Settings may have changed since the last read. Read again.")
    case HomeProblem.addressNotConfirmed: return L("The printer did not report the new address.")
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
