import CoreGraphics
import G80Core
import PrinterKit
import PrinterKitUI
import SwiftUI
import UtilitiesCore

public func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

/// Localized question mark placement, such as ¿…? in Spanish.
public func ask(_ text: String) -> String { String(format: L("%@?"), text) }

extension Status {
  public var label: String { faults.isEmpty ? L("Ready") : faults.map(L).joined(separator: "；") + "；" }
}

extension Binding {
  public func contains<Element>(_ element: Element) -> Binding<Bool> where Value == Set<Element> {
    Binding<Bool>(
      get: { wrappedValue.contains(element) },
      set: {
        if $0 { wrappedValue.insert(element) } else { wrappedValue.remove(element) }
      })
  }
}

/// G80 work with every argument resolved when it is accepted: the exact packets, or the
/// values they are built from. The confirmation's detail is derived from the same arguments.
public enum G80Command: Sendable {
  /// Constant or already built packets, in order.
  case send([Data], skipUSBProbe: Bool = false)
  /// The gallery, built into one download when the gate admits it.
  case downloadLogos([MonoBitmap])
  case cuts(String)
  case readCounters
  case clearCounters(Set<Counter>)
  case clearAllCounters
  case readStatus
  case liveStatus
  /// Counters, then status.
  case refreshStatistics
  case readWireless(Wireless)
  /// One Wi-Fi field: the value and the packet built from it.
  case writeWireless(Wireless, value: String, packet: Data)
  case identify
  /// The serial number typed, the packet built from it and the number that packet carries
  /// (at most 32 bytes).
  case writeSerial(String, packet: Data, sent: String)
  /// Read the fields `form` selects.
  case readSelected(Parameters)
  /// One setter, or every selected one (nil): the packets and the values they were built
  /// from, including a MAC generated when accepted.
  case write(Parameter?, packets: [Data], values: Parameters)
  case factoryDefault(packets: [Data], values: Parameters)
  case restart
  /// Probe the checked interfaces, then feed and cut.
  case interfaceTest(Set<Interface>)
  /// Packets from an existing builder, with the summary its confirmation shows (Home).
  case labeled([Data], detail: String)
  /// Read the fields `request` includes without touching the Parameter Setting form. The
  /// values go to ``Model/fieldsRead`` (Home).
  case readFields(Parameters)
  /// Read the IP address at a new address and check that it is this one (Home, after a new
  /// address was sent).
  case verifyAddress(String)
  case monitor
  /// The editor's bytes when accepted, and the interval.
  case timedSend(Data, every: Duration)

  /// Whether printer-derived values come back, to be shown only while the printer is current.
  public var readsBack: Bool {
    switch self {
    case .readCounters, .clearCounters, .readStatus, .liveStatus, .refreshStatistics, .readWireless, .identify,
      .readSelected, .readFields, .verifyAddress, .interfaceTest, .monitor:
      return true
    default: return false
    }
  }

  /// Whether it writes values read from the printer it was accepted for.
  var usesReadValues: Bool {
    if case .write(nil, _, _) = self { return true }
    return false
  }

  /// The values written, for the confirmation. Passwords are never shown.
  public var detail: String? {
    switch self {
    case .cuts(let count): return count
    case .labeled(_, let detail): return detail
    case .writeWireless(let field, let value, _): return field == .password ? Self.redacted : value
    case .writeSerial(let typed, _, let sent):
      return sent == typed ? sent : sent + "\n" + L("Longer than 32 bytes: only this part is sent.")
    case .write(let field, _, let values):
      let fields = field.map { [$0] } ?? Parameter.allCases.filter(values.sends)
      return fields.compactMap { field in
        values.summary(field).map { L(field.label) + ": " + $0 }
      }.joined(separator: "\n")
    case .factoryDefault(_, let values):
      let lines = Parameter.allCases.filter(values.sends).compactMap { field in
        values.summary(field).map { L(field.label) + ": " + $0 }
      }
      return lines.isEmpty ? nil : lines.joined(separator: "\n")
    case .timedSend(_, let every):
      return "\(Int64((every / .milliseconds(1)).rounded())) ms"
    default: return nil
    }
  }

  /// The packets it writes, when it writes several independent ones; nil otherwise.
  var steps: Int? {
    switch self {
    case .send(let packets, _), .labeled(let packets, _), .write(_, let packets, _): return packets.count
    case .factoryDefault(let packets, _): return packets.count + 2
    case .cuts(let count): return Int(count)
    default: return nil
    }
  }

  /// Shown instead of a password.
  public static let redacted = "••••••••"
}

extension DIP {
  /// The software switches in bit order: name, then the label when clear and when set.
  public static let switches: [(name: String, off: String, on: String)] = [
    ("Cutter", "Enabled", "Disabled"), ("Beeper", "Disabled", "Enabled"),
    ("Density", "Normal", "Dark"), ("Prohibit Chinese", "No", "Yes"),
    ("Characters", "48", "42"), ("Drawer", "Open only", "Open and cut"),
  ]
}

extension Parameters {
  /// The value a field's setter writes, for confirmations.
  public func summary(_ field: Parameter) -> String? {
    switch field {
    case .ip: return ip
    case .gateway: return gateway
    case .mac: return mac
    case .beep:
      // The values the packet carries, as the printer receives them.
      guard (-1...1).contains(beep.enabled) else { return nil }
      let written = beep.written
      return [written.enabled.map { L(["Off", "On"][$0]) } ?? "—",
              String(format: L("%@: %@"), L("Duration"), String(written.duration)),
              String(format: L("%@: %@"), L("Beep count"), String(written.count))].joined(separator: " · ")
    case .bits:
      guard dip.baud >= 0 else { return nil }
      let switches = DIP.switches.indices.map { i in
        let item = DIP.switches[i]
        return L(item.name) + ": " + L(dip.checked & (1 << i) != 0 ? item.on : item.off)
      }
      return ([String(DIP.bauds[dip.baud])] + switches).joined(separator: " · ")
    default:
      guard let index = indices[field], field.options.indices.contains(index) else { return nil }
      return L(field.options[index])
    }
  }
}

@MainActor public final class Model: ObservableObject {
  /// The app's shared connection bar state and hex console.
  public let connection: PrinterConnection
  /// Accepts and checks every write.
  public let dispatch: PrinterDispatch
  /// Every action that touches a printer runs through this gate.
  public var gate: PortGate { dispatch.gate }
  @Published public var tests = Set(Interface.allCases)
  @Published public var lights: [Interface: Bool] = [:]
  @Published public var form = Parameters()
  /// The last read from the current printer returned every selected field.
  @Published public private(set) var read = false
  /// The printer the settings were read from.
  @Published public private(set) var readKey: DestinationKey?
  /// Where each form value came from: a read from one printer, or a profile file. Write
  /// selected sends only fields read from the current printer or loaded from a profile.
  @Published public private(set) var sources: [Parameter: FieldSource] = [:]
  /// The printer whose values are shown, and what each interface's light was tested on.
  private var shownKey: DestinationKey?
  private var shownProbes: [Interface: PrinterAddress] = [:]
  @Published public var admin = Administrator.initial {
    didSet { if admin != oldValue { watchAdmin() } }
  }
  /// Seconds since the last key, click, scroll or mouse move (G025).
  public var idleSeconds: () -> Double = Model.systemIdleSeconds
  public var now: () -> Date = Date.init
  /// How often an active login checks for its timeout.
  public var adminCheckInterval: Duration = .seconds(10)
  private var inactiveSince: Date?
  private var adminWatch: Task<Void, Never>?
  @Published public var serial = ""
  @Published public var model = ""
  /// Bluetooth name, Wi-Fi name and password: read from or typed for the current printer.
  @Published public var wireless: [Wireless: String] = [:]
  @Published public var encodingOverride: PrinterTextEncoding?
  public var encoding: PrinterTextEncoding { encodingOverride ?? form.encoding }
  @Published public var editor = L("Enter the data needs to be printed, and click")
  @Published public var hex = false
  @Published public var interval = "500"
  @Published private var stopping = false
  @Published public var monitoring = false
  @Published public var repeating = false
  @Published public var live = ""
  @Published public var status: Status?
  @Published public var counters: [Counter: Int] = [:]
  /// The last ``G80Command/readFields(_:)`` result from the printer the bar selects.
  @Published public private(set) var fieldsRead: FieldsRead?
  @Published public var alert: String?
  @Published public var notice: String?
  @Published public var busy = false
  /// True from the moment a firmware update is accepted until it ends, including while it
  /// waits for the gate. The app pins the Firmware tab, refuses tool switches, window close
  /// and quit while it is set.
  @Published public private(set) var flashing = false
  /// True until the update's first HID write is about to start; only then may Cancel stop it.
  @Published public private(set) var flashCancellable = false
  /// The updater's waits between protocol steps.
  public var updaterDelay: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  /// The USB printer the status monitor or timed send resolved and pinned when it started.
  @Published public private(set) var timerDevice: USBPrinter?
  /// The operation the running timer loop was accepted as, fixed when it started.
  private var timerOperation: PrinterOperation?
  /// The status monitor and the timed send, each as accepted: every tick is checked against
  /// the operation it belongs to; they share the loop's lease and connection.
  private var monitorOperation: PrinterOperation?
  private var timedOperation: PrinterOperation?
  /// One timed send run and its own count: a send of a stopped run that lands after a new run
  /// started counts for the run it belongs to.
  private final class TimedRun {
    /// Sends completed in this run.
    var sends = 0
    /// The count last written to the log for this run.
    var logged = 0
  }
  /// The current (or last stopped) timed send run.
  private var timedRun = TimedRun()
  private var action: Task<Error?, Never>?
  private var opened: [Session] = []
  private var timer: Task<Void, Never>?
  private var sendEvery: Duration = .milliseconds(500)
  private var nextSend = ContinuousClock.now
  private var nextTick = ContinuousClock.now
  public var timing: Bool { monitoring || repeating || stopping }
  public var blocked: Bool {
    busy || timing || connection.transport != nil || connection.busy || connection.state != .idle
  }

  // G001, G003–G009 Only enumerate on launch. Never choose a serial port implicitly.
  // The shared bar owns the target; detection selects USB printers only.
  init(connection: PrinterConnection, dispatch: PrinterDispatch) {
    self.connection = connection
    self.dispatch = dispatch
  }

  /// Gate refusals go to the footer notice. Other failures open an alert, as before.
  public func problem(_ error: Error) {
    // A cancelled task (the window closing) still reports what reached the printer.
    guard !Task.isCancelled || error is PartialSend || error is FrameInterrupted else { return }
    if error as? OperationRefused == .windowClosed { return }
    if let busy = error as? GateBusyError {
      notice = GateText.refusal(busy)
      connection.log.append(.info, Data(), note: notice)
      return
    }
    alert = explanation(error)
    connection.log.append(.error, Data(), note: alert)
  }

  /// Run local work (files, parsing) that writes nothing to a printer.
  public func perform(_ work: @escaping @MainActor () async throws -> Void) {
    guard !blocked else { return }
    busy = true
    notice = nil
    opened = []
    action = Task {
      defer {
        busy = false
        flashing = false
        flashCancellable = false
        action = nil
        endFinishing()
      }
      do { try await work() } catch { self.problem(error) }
      await self.review()
      return nil
    }
  }

  /// G014 Report, without blocking, an Ethernet action sent without a probe reply.
  private func review() async {
    for printer in opened {
      if await printer.unconfirmed { notice = L("No probe reply. Sent without confirmation.") }
    }
    opened = []
  }

  /// Cancel the running action. A firmware update can be cancelled only before its first
  /// HID write. An NV definition that started is finished first, and the footer says so.
  public func cancel() {
    guard !flashing || flashCancellable, let action else { return }
    action.cancel()
    if dispatch.framesRunning > 0 {
      finishing = true
      notice = L("Finishing the transfer…")
    }
  }

  /// Cancel was clicked while a frame was being written: the action ends when it is.
  @Published public private(set) var finishing = false

  /// The Finishing notice goes when the action ended.
  private func endFinishing() {
    guard finishing else { return }
    finishing = false
    if notice == L("Finishing the transfer…") { notice = nil }
  }

  // MARK: Accepting work

  /// Accept `command` for the bar's printer now. Nil, with the reason shown, when nothing
  /// usable is selected.
  public func prepare(_ command: G80Command, sensitive: Bool = false) -> PrinterOperation? {
    destinationMayHaveChanged()
    do {
      if case .interfaceTest(let tests) = command {
        return try dispatch.acceptInterfaceTest(command, interfaces: tests)
      }
      return try dispatch.acceptSelected(.g80(command), owner: .g80, detail: command.detail, sensitive: sensitive,
                                         route: dispatch.g80Route)
    } catch {
      problem(error)
      return nil
    }
  }

  /// Accept `command` now and run it. `then` runs after it succeeded.
  public func submit(_ command: G80Command, sensitive: Bool = false, then: (@MainActor () -> Void)? = nil) {
    guard !blocked, let operation = prepare(command, sensitive: sensitive) else { return }
    run(operation, then: then)
  }

  /// Run an accepted operation once the gate admits it. Its transport opens only for the
  /// destination it was accepted for, after ``PrinterDispatch/admit(_:)``.
  public func run(_ operation: PrinterOperation, then: (@MainActor () -> Void)? = nil) {
    guard case .g80(let command) = operation.command else { return }
    if case .monitor = command { return start(operation, send: false) }
    if case .timedSend = command { return start(operation, send: true) }
    launch(operation, command) { error in
      if let error { self.report(error, of: command) } else { then?() }
    }
  }

  /// Run an accepted operation and wait for it. The error is returned instead of shown, so
  /// Home can word it; nil means every byte was sent and every reply accepted.
  public func outcome(of operation: PrinterOperation) async -> Error? {
    guard case .g80(let command) = operation.command else { return OperationRefused.noPrinter }
    switch command {
    case .monitor, .timedSend: return OperationRefused.noPrinter
    default: break
    }
    guard let task = launch(operation, command, finished: { _ in }) else { return Busy() }
    return await task.value
  }

  /// The tool already runs an action or a timer.
  public struct Busy: Error {}

  /// Start an action's task. `finished` runs inside it with its error, before the Ethernet
  /// probe review. Nil when another action or a timer runs.
  @discardableResult
  private func launch(_ operation: PrinterOperation, _ command: G80Command,
                      finished: @escaping @MainActor (Error?) -> Void) -> Task<Error?, Never>? {
    guard !blocked else { return nil }
    busy = true
    notice = nil
    opened = []
    let task = Task { () -> Error? in
      defer {
        busy = false
        action = nil
        endFinishing()
      }
      var failure: Error?
      do {
        if let other = gate.waitingFor(.g80) { notice = GateText.waiting(other) }
        try await gate.run(.g80) {
          notice = nil
          try await execute(command, operation)
        }
      } catch {
        failure = error
      }
      finished(failure)
      await self.review()
      return failure
    }
    action = task
    return task
  }

  /// Show a failed action: Write selected refused for another printer reads again.
  private func report(_ error: Error, of command: G80Command) {
    if case OperationRefused.destinationChanged = error, command.usesReadValues {
      // Write selected sends values read from the printer it was accepted for.
      invalidateRead()
      problem(DestinationChanged())
    } else {
      problem(error)
    }
  }

  /// Whether values read by `operation` still belong to the printer shown.
  private func current(_ operation: PrinterOperation) -> Bool {
    operation.session == dispatch.session && operation.key == dispatch.currentKey
  }

  /// Whether the interface the probe at `destination` tested still resolves to the same printer.
  private func probeCurrent(_ operation: PrinterOperation, _ interface: Interface) -> Bool {
    let slot = PrinterDispatch.slot(for: interface)
    return operation.session == dispatch.session && operation.accepted[slot] != nil
      && dispatch.resolve(slot) == operation.accepted[slot]
  }

  private static func interface(_ destination: PrinterDestination) -> Interface {
    switch destination {
    case .usb: return .usb
    case .tcp: return .ethernet
    default: return .serial
    }
  }

  /// A session on the operation's destination, or one of its probes. Its transport checks
  /// the operation before every open and every write.
  private func session(_ operation: PrinterOperation, at destination: PrinterDestination? = nil) async throws -> Session {
    try await link(operation, at: destination).session
  }

  private func link(_ operation: PrinterOperation, at destination: PrinterDestination? = nil) async throws
    -> (session: Session, transport: AdmittedTransport)
  {
    let target = destination ?? operation.destination
    let link = try dispatch.transport(for: operation, at: target)
    if !operation.sensitive { await link.setTrafficLog(connection.log) }
    let kind = Self.interface(target)
    var rate = Session.slowestRate
    if case .serial(_, let configuration) = target { rate = Session.bytesPerSecond(serial: configuration) }
    let printer = Session(link, kind: kind, timeout: kind == .serial ? .milliseconds(500) : .seconds(2), bytesPerSecond: rate)
    if busy { opened.append(printer) }
    return (printer, link)
  }

  private func execute(_ command: G80Command, _ operation: PrinterOperation) async throws {
    if case .interfaceTest(let tests) = command { return try await interfaceTest(tests, operation) }
    let kind = Self.interface(operation.destination)
    let (printer, link) = try await self.link(operation)
    do {
      try await execute(command, on: printer, operation)
      if current(operation) { lights[kind] = true }
    } catch {
      if current(operation), !(error is OperationRefused) { lights[kind] = false }
      // Independent packets stop between packets; say how many were written.
      let sent = await link.completedWrites
      if let total = command.steps, sent > 0, sent < total { throw PartialSend(sent: sent, total: total, reason: error) }
      throw error
    }
  }

  private func execute(_ command: G80Command, on printer: Session, _ operation: PrinterOperation) async throws {
    /// Publish a read only while its printer is still the one shown.
    func attributed(_ publish: () -> Void) { if current(operation) { publish() } }
    switch command {
    case .send(let packets, let skip):
      try await printer.send(packets, skipUSBProbe: skip)
    case .labeled(let packets, _):
      try await printer.send(packets)
    case .readFields(let request):
      let result = try await printer.readSelected(request)
      guard current(operation), let key = operation.key else { throw DestinationChanged() }
      let fields = Parameter.allCases.filter { result.form.includes($0) && !result.rejected.contains($0) }
      fieldsRead = FieldsRead(key: key, values: result.form, fields: Set(fields), rejected: Set(result.rejected))
    case .verifyAddress(let ip):
      let result = try await printer.readSelected(Parameters.request([.ip]))
      guard !result.rejected.contains(.ip), result.form.ip == ip else { throw HomeProblem.addressNotConfirmed }
    case .downloadLogos(let images):
      let bytes = try await Task.detached { try G80.logos(images) }.value
      // One NV definition: the probe and the last check stay cancellable, the bytes do not.
      try await printer.send([bytes], frame: true)
      alert = L("Wait for the red light before using the printer.")
    case .cuts(let count):
      try await printer.cuts(count)
    case .readCounters:
      let values = try await Counter.parse(printer.query(G80.counters, length: 30))
      attributed { counters = values }
    case .clearCounters(let fields):
      let values = try await printer.clear(fields)
      attributed { counters = values }
    case .clearAllCounters:
      try await printer.send([G80.clearAll])
      attributed { counters = [:] }
    case .readStatus:
      let value = try await printer.status()
      attributed { status = value }
    case .liveStatus:
      let value = try await Status(printer.query(G80.live, length: 9, probe: false))
      attributed { status = value }
    case .refreshStatistics:
      let values = try await Counter.parse(printer.query(G80.counters, length: 30))
      attributed { counters = values }
      let value = try await printer.status()
      attributed { status = value }
    case .readWireless(let field):
      let reply = try await printer.query(field.read, length: 24)
      let value = try Wireless.parse(reply).replacingOccurrences(of: "\0", with: "")
      attributed { wireless[field] = value }
    case .writeWireless(_, _, let packet):
      try await printer.send([packet])
    case .identify:
      let info = try await Identity(printer.query(G80.identity, length: 70))
      attributed {
        serial = info.serial.replacingOccurrences(of: "\0", with: "")
        model = info.model.replacingOccurrences(of: "\0", with: "")
      }
    case .writeSerial(let value, let packet, _):
      try await printer.send([packet])
      if current(operation), serial == value { serial = "" }
    case .readSelected(let request):
      invalidateRead()
      let result = try await printer.readSelected(request)
      // A read that finished after the printer changed belongs to the other printer: dropped.
      guard current(operation), let key = operation.key else { throw DestinationChanged() }
      form = result.form
      for field in Parameter.allCases where result.form.includes(field) && !result.rejected.contains(field) {
        sources[field] = .printer(key)
      }
      read = result.rejected.isEmpty
      readKey = read ? key : nil
      if !read {
        alert = L("Unexpected printer reply") + " · " + result.rejected.map { L($0.label) }.joined(separator: ", ")
      }
    case .write(let field, let packets, let values):
      try await printer.send(packets)
      // Only a generated MAC changes the form; edits made meanwhile stay.
      if current(operation), values.mac != form.mac, field == .mac || (field == nil && values.sends(.mac)) {
        form.mac = values.mac
      }
      if field == .bits || (field == nil && values.sends(.bits)) {
        alert = L("Check the host baud after changing DIP settings.")
      }
    case .factoryDefault(let packets, let values):
      try await printer.factory(packets)
      if current(operation), values.sends(.mac), values.mac != form.mac { form.mac = values.mac }
    case .restart:
      try await printer.send([G80.restart])
      if current(operation) { lights = [:] }
    case .interfaceTest, .monitor, .timedSend:
      throw OperationRefused.noPrinter
    }
  }

  // MARK: Actions

  /// Restart the printer the shared bar names now.
  public func restart() { submit(.restart) }

  /// G010–G013 Each checked link is independent of the feed/cut destination. Every
  /// interface's printer and the feed/cut destination are fixed when the test is accepted.
  public func testInterfaces() { submit(.interfaceTest(tests)) }

  private func interfaceTest(_ tests: Set<Interface>, _ operation: PrinterOperation) async throws {
    var failures: [String] = []
    for kind in Interface.allCases where tests.contains(kind) {
      do {
        guard let probe = operation.probes[kind] else { throw G80Error.target }
        try await session(operation, at: probe).test()
        if probeCurrent(operation, kind) { lights[kind] = true }
      } catch let refused as OperationRefused {
        throw refused
      } catch {
        if probeCurrent(operation, kind) || operation.probes[kind] == nil { lights[kind] = false }
        failures.append(kind.label + " · " + explanation(error))
      }
    }
    try Task.checkCancellation()
    do { try await session(operation).feedAndCut() } catch let refused as OperationRefused { throw refused } catch {
      failures.append(explanation(error))
    }
    if !failures.isEmpty { alert = failures.joined(separator: "\n") }
  }

  private func explanation(_ error: Error) -> String {
    switch error {
    case let frame as FrameInterrupted:
      return POSAppModel.frameMessage(frame, reason: explanation(frame.reason))
    case let partial as PartialSend:
      return String(format: L("%lld of %lld steps sent, then it stopped. %@"), Int64(partial.sent), Int64(partial.total),
                    partial.reason is OperationRefused ? POSAppModel.reason(partial.reason) : explanation(partial.reason))
    case let error as GateBusyError: return GateText.refusal(error)
    case is DestinationChanged: return L("The printer changed after its settings were read. Read them again.")
    case OperationRefused.destinationChanged, OperationRefused.windowClosed:
      return L("The printer selection changed before this command was sent. Nothing was sent.")
    case OperationRefused.noPrinter: return L(G80Error.target.rawValue)
    case OperationRefused.interfaceGone, OperationRefused.queueUnavailable, OperationRefused.restartNeeded,
      OperationRefused.startAgain, OperationRefused.anotherRestartNeeded(_):
      return POSAppModel.message(for: error)
    case let error as TransportError: return GateText.transport(error)
    case let error as G80Error: return L(error.rawValue)
    case FirmwareFileError.shortRecord(let line):
      return String(format: L("Line %lld: data record under 16 bytes"), line)
    case FirmwareFileError.checksum(let line):
      return String(format: L("Line %lld: checksum mismatch"), line)
    case FirmwareFileError.overlap(let line):
      return String(format: L("Line %lld: data overlaps an earlier record"), line)
    case FirmwareFileError.outOfOrder(let line):
      return String(format: L("Line %lld: data out of address order"), line)
    case FirmwareFileError.gap(let line):
      return String(format: L("Line %lld: gap in the firmware data"), line)
    case FirmwareFileError.addressOverflow(let line):
      return String(format: L("Line %lld: data ends past the 32-bit address space"), line)
    case FirmwareFileError.startAddress(let found, let expected):
      return String(format: L("The HEX file starts at 0x%08X; the G80 application starts at 0x%08X."), found, expected)
    default: return error.localizedDescription
    }
  }

  // MARK: Firmware

  /// G161 Fix a firmware update for one bootloader attach: refused when the bootloader has
  /// no registry identity, since an identical replacement could not be told apart, or no USB
  /// location, since an interrupted transfer could not be tied to its port.
  public func prepareFlash(_ firmware: Firmware, to device: HIDPrinter, detail: String? = nil) -> PrinterOperation? {
    guard device.registryEntryID != nil, device.locationID != nil else {
      alert = L("This bootloader cannot be identified. Reconnect it and try again.")
      return nil
    }
    do {
      return try dispatch.acceptExplicit(.firmware(firmware), owner: .g80, destination: .hid(device),
                                         name: device.product ?? L("Device connected"), detail: detail,
                                         accepted: [.bootloader: .bootloader(device)])
    } catch {
      problem(error)
      return nil
    }
  }

  /// Flash `firmware` into `device`, accepted now.
  @discardableResult
  public func flash(
    _ firmware: Firmware, to device: HIDPrinter,
    progress: @escaping @MainActor (Updater.Phase) -> Void = { _ in },
    ended: @escaping @MainActor (Bool) -> Void = { _ in }
  ) -> Bool {
    guard !blocked, let operation = prepareFlash(firmware, to: device) else { return false }
    return flash(operation, progress: progress, ended: ended)
  }

  /// G161 Run an accepted firmware update. Pins the update synchronously, so nothing can
  /// switch away while it waits for the gate; holds the gate's lease for the whole transfer.
  /// Returns false when another action runs.
  @discardableResult
  public func flash(
    _ operation: PrinterOperation,
    progress: @escaping @MainActor (Updater.Phase) -> Void = { _ in },
    ended: @escaping @MainActor (Bool) -> Void = { _ in }
  ) -> Bool {
    guard !blocked, case .firmware(let firmware) = operation.command, case .hid(let device) = operation.destination else {
      return false
    }
    perform { [self] in
      var succeeded = false
      defer { ended(succeeded) }
      // The flash holds the gate throughout: POS Printer Test is refused until it ends.
      let lease = try await gate.begin(GateActivity(.g80, L("Firmware Upgrade")))
      defer { gate.end(lease) }
      try Task.checkCancellation()
      let link = try await dispatch.firmwareTransport(operation)
      try Task.checkCancellation()
      let updater = Updater(link, inputSize: device.inputSize, outputSize: device.outputSize, delay: updaterDelay)
      do {
        try await updater.flash(firmware) { phase in
          await MainActor.run {
            // The first HID write follows; from here the update must run to the end.
            if phase == .options { self.flashCancellable = false }
            progress(phase)
          }
        }
      } catch {
        // A transfer that failed once a report was handed to the transport is an interrupted
        // frame; a cancel before that touched nothing.
        if await updater.reportsHandedOver > 0 { dispatch.frameInterrupted(operation.destination) }
        throw error
      }
      alert = L("Upgrade completed. Close the print head.")
      succeeded = true
    }
    flashing = true
    flashCancellable = true
    return true
  }

  // MARK: Read state follows the printer

  /// Whether Write selected may send now: every field it would send was read from this very
  /// printer or loaded from a profile.
  public var canWriteSelected: Bool { covers(form, for: dispatch.currentKey) }

  /// Whether every field `form` would send in a batch has a source valid for `key`.
  private func covers(_ form: Parameters, for key: DestinationKey) -> Bool {
    let fields = Parameter.allCases.filter(form.sends)
    return !fields.isEmpty && fields.allSatisfy { sources[$0] == .profile || sources[$0] == .printer(key) }
  }

  /// The destination may have changed: clear what belongs to another printer, at once. Each
  /// interface's light goes when its own printer changes; what was read (settings and the
  /// form values read from the previous printer, identity, Wi-Fi fields, status, counters)
  /// goes when the bar's printer changes. Values loaded from a profile stay.
  public func destinationMayHaveChanged() {
    var probes: [Interface: PrinterAddress] = [:]
    for kind in Interface.allCases {
      if let address = dispatch.resolve(PrinterDispatch.slot(for: kind)) { probes[kind] = address }
    }
    for kind in Interface.allCases where shownProbes[kind] != probes[kind] && lights[kind] != nil {
      lights[kind] = nil
    }
    shownProbes = probes
    let key = dispatch.currentKey
    guard key != shownKey else { return }
    shownKey = key
    if read || readKey != nil { invalidateRead() }
    let stale = sources.filter { $0.value != .profile && $0.value != .printer(key) }.keys
    if !stale.isEmpty {
      var cleared = form
      for field in stale { cleared.clear(field) }
      form = cleared
      for field in stale { sources[field] = nil }
    }
    if !serial.isEmpty { serial = "" }
    if !model.isEmpty { model = "" }
    if !wireless.isEmpty { wireless = [:] }
    if status != nil { status = nil }
    if !counters.isEmpty { counters = [:] }
    if fieldsRead != nil { fieldsRead = nil }
    // The monitor's text belongs to the printer it watches: cleared at once, shown again only
    // by a tick on the printer the bar selects.
    if !live.isEmpty { live = "" }
  }

  /// The form no longer matches what a printer holds (another printer, or a loaded profile).
  public func invalidateRead() {
    read = false
    readKey = nil
  }

  struct DestinationChanged: Error {}

  /// G019 Load a profile file: an explicit source of values, which Write selected may send
  /// to the printer that is current when it is clicked.
  public func loadProfile(_ data: Data) throws {
    var loaded = form
    try loaded.load(data)
    form = loaded
    invalidateRead()
    sources = Dictionary(uniqueKeysWithValues: Parameter.allCases.map { ($0, .profile) })
  }

  // G037 Read the selected settings from the current printer.
  public func readSelected() { submit(.readSelected(form)) }

  /// G038 Fix Write selected now: only fields read from this very printer or loaded from a
  /// profile, with the packets built from the form's values now.
  public func prepareWriteSelected() -> PrinterOperation? {
    destinationMayHaveChanged()
    guard covers(form, for: dispatch.currentKey) else {
      alert = L("The printer changed after its settings were read. Read them again.")
      invalidateRead()
      return nil
    }
    return prepareWrite(nil)
  }

  public func writeSelected() {
    guard !blocked, let operation = prepareWriteSelected() else { return }
    run(operation)
  }

  /// Fix one setter, or every selected one (nil), now: the packets are built from the form's
  /// values now and never read again. A value read from another printer is refused.
  public func prepareWrite(_ field: Parameter?) -> PrinterOperation? {
    destinationMayHaveChanged()
    let key = dispatch.currentKey
    let fields = field.map { [$0] } ?? Parameter.allCases.filter(form.sends)
    if fields.contains(where: { if case .printer(let other)? = sources[$0] { return other != key } else { return false } }) {
      alert = L("The printer changed after its settings were read. Read them again.")
      return nil
    }
    var values = form
    do {
      let packets = try field.map { [try values.write($0)] } ?? values.writes()
      return prepare(.write(field, packets: packets, values: values))
    } catch {
      problem(error)
      return nil
    }
  }

  /// Write one setting, or every selected one, with the values now.
  public func write(_ field: Parameter?) {
    guard !blocked, let operation = prepareWrite(field) else { return }
    run(operation)
  }

  /// G156 Fix factory default now, with the selected settings' packets built now.
  public func prepareFactoryDefault() -> PrinterOperation? {
    destinationMayHaveChanged()
    var values = form
    do {
      let packets = try values.writes()
      return prepare(.factoryDefault(packets: packets, values: values))
    } catch {
      problem(error)
      return nil
    }
  }

  public func factoryDefault() {
    guard !blocked, let operation = prepareFactoryDefault() else { return }
    run(operation)
  }

  // G015–G016, G154–G155 Main and factory panels bind to the same values.
  public func identify() { submit(.identify) }

  /// Fix Set SN now, with the number typed now.
  public func prepareSerial() -> PrinterOperation? {
    destinationMayHaveChanged()
    let value = serial
    do {
      let packet = try G80.serial(value, encoding: encoding)
      // The number as the packet carries it: 32 bytes at most, zero-padded.
      var field = Data(packet.suffix(32))
      while field.last == 0 { field.removeLast() }
      return prepare(.writeSerial(value, packet: packet, sent: encoding.decode(field)))
    } catch {
      problem(error)
      return nil
    }
  }

  public func writeSerial() {
    guard !blocked, let operation = prepareSerial() else { return }
    run(operation)
  }

  /// Fix a Wi-Fi setter now, with the value typed now. The password is kept out of the
  /// traffic log and the confirmation.
  public func prepareWireless(_ field: Wireless) -> PrinterOperation? {
    destinationMayHaveChanged()
    let value = wireless[field] ?? ""
    do {
      let packet = try field.write(value, encoding: encoding)
      return prepare(.writeWireless(field, value: value, packet: packet), sensitive: field == .password)
    } catch {
      problem(error)
      return nil
    }
  }

  /// Load a Wi-Fi or Bluetooth field from the printer.
  public func readWireless(_ field: Wireless) { submit(.readWireless(field), sensitive: field == .password) }

  /// Fix Send now, with the editor's bytes now.
  public func prepareTransfer() -> PrinterOperation? {
    do { return prepare(.send([try transfer()])) } catch {
      problem(error)
      return nil
    }
  }

  /// Fix Print code page now, with the code page chosen now.
  public func prepareCodePage() -> PrinterOperation? {
    guard let i = form.indices[.page], CodePage.all.indices.contains(i) else {
      problem(G80Error.invalid)
      return nil
    }
    do { return prepare(.send([try CodePage.all[i].printJob(encoding: encoding)], skipUSBProbe: true)) } catch {
      problem(error)
      return nil
    }
  }

  /// Fix Print logo now, with the number and magnification chosen now.
  public func preparePrintLogo(_ number: String, scale: Int) -> PrinterOperation? {
    do { return prepare(.send([try G80.printLogo(number, scale: scale)], skipUSBProbe: true)) } catch {
      problem(error)
      return nil
    }
  }

  public func transfer() throws -> Data {
    if editor.isEmpty { editor = L("Enter the data needs to be printed, and click") }
    return try G80.transfer(editor, hex: hex, encoding: encoding)
  }

  // G031 Leave mode and text intact on a failed conversion.
  public func toggleHex(_ value: Bool) {
    do {
      let bytes = try G80.transfer(editor, hex: hex, encoding: encoding)
      editor = value ? HexCodec.format(bytes, separator: "") : encoding.decode(bytes)
      hex = value
    } catch { problem(error) }
  }

  // MARK: Timers

  /// Fix Timed send now: the editor's bytes and the interval now.
  public func prepareTimedSend() -> PrinterOperation? {
    do {
      let every = try G80.interval(interval)
      return prepare(.timedSend(try transfer(), every: every))
    } catch {
      problem(error)
      return nil
    }
  }

  // G032–G034, G165–G166 Both timers share one serialized loop. No queued ticks.
  /// Start or stop a timer. Starting accepts it now.
  public func toggleTimer(send: Bool) {
    guard !stopping else { return }
    if send ? repeating : monitoring { return stop(send: send) }
    guard let operation = send ? prepareTimedSend() : prepare(.monitor) else { return }
    start(operation, send: send)
  }

  private func stop(send: Bool) {
    if send {
      repeating = false
      timedOperation = nil
      reportTimedStop(timedRun)
    } else {
      monitoring = false
      monitorOperation = nil
      live = ""
    }
    // A frame being written is finished first: say so instead of appearing stuck.
    if dispatch.framesRunning > 0 { notice = L("Finishing the transfer…") }
    if !timing {
      stopping = true
      timer?.cancel()
    }
  }

  /// Start a timer accepted earlier. A timer joining the running loop must have been
  /// accepted for the loop's printer.
  private func start(_ operation: PrinterOperation, send: Bool) {
    guard !stopping, case .g80(let command) = operation.command else { return }
    guard operation.session == dispatch.session, operation.dispatcher == dispatch.identity, !dispatch.closing else {
      problem(OperationRefused.windowClosed)
      return
    }
    if let running = timerOperation, running.destination != operation.destination || running.key != operation.key {
      problem(OperationRefused.destinationChanged)
      return
    }
    if send {
      guard !repeating, case .timedSend(_, let every) = command else { return }
      // The timed send keeps its own operation: each tick checks it, even when it joins a
      // monitor accepted later.
      timedOperation = operation
      timedRun = TimedRun()
      sendEvery = every
      nextSend = .now + every
      repeating = true
    } else {
      guard !monitoring, case .monitor = command else { return }
      monitorOperation = operation
      monitoring = true
      live = ""
      nextTick = .now + .seconds(1)
    }
    guard timer == nil else { return }
    // The destination is fixed now, so unplugging the printer while the loop waits for the
    // gate stops the loop instead of moving it to another printer.
    timerOperation = operation
    if case .usb(let printer) = operation.destination { timerDevice = printer } else { timerDevice = nil }
    timer = Task { await timerLoop(operation) }
  }

  private func timerLoop(_ operation: PrinterOperation) async {
    let kind = Self.interface(operation.destination)
    var printer: Session?
    var lease: GateLease?
    defer {
      if let lease { gate.end(lease) }
      timerDevice = nil
      timerOperation = nil
      monitorOperation = nil
      timedOperation = nil
      timer = nil
      stopping = false
      monitoring = false
      repeating = false
      live = ""
      if notice == L("Finishing the transfer…") { notice = nil }
    }
    do {
      // Both timers hold the gate for their whole run, so the other tool cannot send between ticks.
      lease = try await gate.begin(GateActivity(.g80, L(monitoring ? "Status monitor" : "Timed send")))
      let link = try await session(operation)
      printer = link
      while timing {
        try Task.checkCancellation()
        if monitoring && nextTick <= .now, let monitor = monitorOperation {
          try await dispatch.admit(monitor)
          let current = try await link.tick()
          if monitoring, self.current(monitor) { live = current.label }
          if self.current(operation) { lights[kind] = true }
          nextTick = .now + .seconds(1)
        }
        if repeating && nextSend <= .now, let timed = timedOperation, case .g80(.timedSend(let bytes, _)) = timed.command {
          let run = timedRun
          do {
            try await dispatch.admit(timed)
            // The run is checked again right before the write: Stop or a refusal while the
            // port opened sends nothing.
            try await link.timedSend(bytes) { [weak self] in
              guard let self else { throw TimedRunEnded(refused: nil) }
              try await self.checkTimedRun(timed)
            }
          } catch let refused as OperationRefused {
            timedRunStale(timed, refused)
            continue
          } catch let ended as TimedRunEnded {
            if let refused = ended.refused { timedRunStale(timed, refused) }
            continue
          }
          run.sends += 1
          // Stopped while this send was being written: the count shown includes it.
          if timedOperation?.id != timed.id { reportTimedStop(run) }
          if self.current(operation) { lights[kind] = true }
          nextSend = .now + sendEvery
        }
        let wake = min(monitoring ? nextTick : nextSend, repeating ? nextSend : nextTick)
        try await Task.sleep(until: min(wake, .now + .milliseconds(50)), clock: .continuous)
      }
    } catch {
      // A frame that failed is always reported, even after Stop or the window closing: its
      // printer is quarantined and the user must know why.
      if !Task.isCancelled || error is FrameInterrupted {
        if !(error is GateBusyError) && !(error is OperationRefused) && current(operation) { lights[kind] = false }
        if repeating || error is FrameInterrupted { stoppedRepeating(error) } else { problem(error) }
      }
    }
    // Every other end of a timed send (the window closing, the printer unplugged) still says
    // how many sends completed.
    if repeating { reportTimedStop(timedRun) }
    await printer?.stop()
  }

  /// A timed send run ended before its write: stopped (no reason) or refused.
  private struct TimedRunEnded: Error {
    let refused: OperationRefused?
  }

  /// Whether `timed` is still the running timed send, and still admitted.
  private func checkTimedRun(_ timed: PrinterOperation) async throws {
    guard repeating, timedOperation?.id == timed.id else { throw TimedRunEnded(refused: nil) }
    do { try await dispatch.admit(timed) } catch let refused as OperationRefused { throw TimedRunEnded(refused: refused) }
  }

  /// This timed send is stale (another window session, another printer): it stops; a monitor
  /// sharing the loop goes on under its own operation.
  private func timedRunStale(_ timed: PrinterOperation, _ refused: OperationRefused) {
    guard timedOperation?.id == timed.id else { return }
    repeating = false
    timedOperation = nil
    stoppedRepeating(refused)
  }

  /// A timed send run stopped (Stop, the window closing, the printer unplugged): say how many
  /// sends it completed, in the footer and once per count in the traffic log.
  private func reportTimedStop(_ run: TimedRun) {
    guard run.sends > 0 else { return }
    notice = String(format: L("Timed send stopped. Sends completed: %lld."), Int64(run.sends))
    guard run.logged != run.sends, let notice else { return }
    run.logged = run.sends
    connection.log.append(.info, Data(), note: notice)
  }

  /// The current timed send run stopped: say how many sends it completed, never “nothing was
  /// sent”.
  private func stoppedRepeating(_ error: Error) {
    let run = timedRun
    guard run.sends > 0 else { return problem(error) }
    if error as? OperationRefused == .windowClosed { return reportTimedStop(run) }
    run.logged = run.sends
    let reason = error is OperationRefused ? POSAppModel.reason(error) : explanation(error)
    alert = String(format: L("Timed send stopped. Sends completed: %lld."), Int64(run.sends)) + " " + reason
    connection.log.append(.error, Data(), note: alert)
  }

  /// Stop both timers, for example when their USB printer is unplugged.
  public func stopTimers() {
    guard timing, !stopping else { return }
    stopping = true
    timer?.cancel()
  }

  /// Cancel the running action (unless flashing) and both timers, and wait until they ended
  /// and closed their links. A firmware update past its first HID write and an NV definition
  /// that started run to the end, and this waits for them.
  public func stopAll() async {
    let timer = self.timer
    let action = self.action
    stopTimers()
    cancel()
    await timer?.value
    await action?.value
  }

  // MARK: Administrator timeout (G025)

  /// The window became active or inactive. Tracked here, not in G80's view, so time spent
  /// in POS Printer Test counts too.
  public func windowActivityChanged(active: Bool) {
    if active {
      expireAdmin()
      inactiveSince = nil
    } else if inactiveSince == nil {
      inactiveSince = now()
    }
  }

  /// Log out after ten minutes of inactivity or deactivation.
  public func expireAdmin() {
    guard admin == .active else { return }
    var state = admin
    state.expire(idle: idleSeconds(), inactive: inactiveSince.map { now().timeIntervalSince($0) } ?? 0)
    if state == .locked {
      admin = .locked
      alert = L("Logged out")
    }
  }

  private func watchAdmin() {
    adminWatch?.cancel()
    adminWatch = nil
    guard admin == .active else { return }
    let interval = adminCheckInterval
    adminWatch = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: interval) } catch { return }
        guard let self, self.admin == .active else { return }
        self.expireAdmin()
      }
    }
  }

  nonisolated public static func systemIdleSeconds() -> Double {
    [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel].map {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
    }.min() ?? 0
  }

  // G172
  public func close() {
    Preferences.save(connection.host)
    timer?.cancel()
    cancel()
  }
}

/// Fields read by ``G80Command/readFields(_:)``, with the printer they came from.
public struct FieldsRead: Equatable, Sendable {
  /// The printer the values were read from.
  public let key: DestinationKey
  /// The request with every accepted reply applied.
  public let values: Parameters
  /// Fields the printer answered with a known value.
  public let fields: Set<Parameter>
  /// Fields whose reply was not understood.
  public let rejected: Set<Parameter>
}

/// Where a G80 form value came from.
public enum FieldSource: Equatable, Sendable {
  /// Read from the printer with this destination key.
  case printer(DestinationKey)
  /// Loaded from a profile file.
  case profile
}

extension Parameters {
  /// Put one field back to its initial, unread value.
  mutating func clear(_ field: Parameter) {
    let blank = Parameters()
    switch field {
    case .ip: ip = blank.ip
    case .gateway: gateway = blank.gateway
    case .mac: mac = blank.mac
    case .bits: dip = blank.dip
    case .beep: beep = blank.beep
    default: indices[field] = blank.indices[field]
    }
  }
}

extension Interface {
  public var label: String {
    switch self {
    case .serial: "RS232"
    case .usb: "USB"
    case .ethernet: "Ethernet"
    }
  }
}
