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

@MainActor public final class Model: ObservableObject {
  /// The app's shared connection bar state and hex console.
  public let connection: PrinterConnection
  /// Every action that touches a printer runs through this gate.
  public let gate: PortGate
  @Published public var tests = Set(Interface.allCases)
  @Published public var lights: [Interface: Bool] = [:]
  @Published public var form = Parameters()
  /// The last read from the current printer returned every selected field.
  @Published public private(set) var read = false
  /// The printer the settings were read from.
  @Published public private(set) var readKey: String?
  /// Where each form value came from: a read from one printer, or a profile file. Write
  /// selected sends only fields read from the current printer or loaded from a profile.
  @Published public private(set) var sources: [Parameter: FieldSource] = [:]
  /// Identity of the printer each interface would reach now. The app derives it from the
  /// shared bar and the resolved USB printer, including its attach session.
  public var destinationKeys: @MainActor () -> [Interface: String] = { [:] }
  private var shownKeys: [Interface: String] = [:]
  private var shownKey: String?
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
  @Published public var alert: String?
  @Published public var notice: String?
  @Published public var busy = false
  /// True from the moment a firmware update is accepted until it ends, including while it
  /// waits for the gate. The app pins the Firmware tab, refuses tool switches, window close
  /// and quit while it is set.
  @Published public private(set) var flashing = false
  /// True until the update's first HID write; only then may Cancel stop it.
  @Published public private(set) var flashCancellable = false
  /// The firmware bootloaders present, for the flash's last check.
  public var hidDiscover: @Sendable () async -> [HIDPrinter] = { await HIDTransport.discover() }
  /// The transport for a bootloader.
  public var hidTransport: @Sendable (HIDPrinter) -> any PrinterTransport = { device in
    HIDTransport(match: HIDMatch(locationID: device.locationID), reportID: 1, reportSize: device.outputSize)
  }
  /// The updater's waits between protocol steps.
  public var updaterDelay: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  /// The USB printer the status monitor or timed send resolved and pinned when it started.
  @Published public private(set) var timerDevice: USBPrinter?
  /// Resolves the shared USB choice to one present printer, including an any-printer choice.
  /// Nil uses the connection's own selection.
  public var resolveUSB: (@MainActor () -> USBPrinter?)?
  /// Whether this very attach of a USB printer is still present. Set by the app from
  /// discovery; nil checks the connection's list.
  public var usbPresent: (@MainActor (USBPrinter) -> Bool)?
  /// The interface the running timer loop uses, fixed when it started.
  private var timerKind: Interface?
  private var action: Task<Void, Never>?
  private var opened: [Session] = []
  private var timer: Task<Void, Never>?
  private var sendEvery: Duration = .milliseconds(500)
  private var nextSend = ContinuousClock.now
  private var nextTick = ContinuousClock.now
  public var timing: Bool { monitoring || repeating || stopping }
  public var blocked: Bool {
    busy || timing || connection.transport != nil || connection.busy || connection.state != .idle
  }
  public var target: Interface {
    switch connection.kind {
    case .usb: return .usb
    case .tcp: return .ethernet
    default: return .serial
    }
  }

  // G001, G003–G009 Only enumerate on launch. Never choose a serial port implicitly.
  // The shared bar owns the target; detection selects USB printers only.
  public init(connection: PrinterConnection, gate: PortGate) {
    self.connection = connection
    self.gate = gate
  }

  /// Gate refusals go to the footer notice. Other failures open an alert, as before.
  public func problem(_ error: Error) {
    guard !Task.isCancelled else { return }
    if let busy = error as? GateBusyError {
      notice = GateText.refusal(busy)
      connection.log.append(.info, Data(), note: notice)
      return
    }
    alert = explanation(error)
    connection.log.append(.error, Data(), note: alert)
  }

  public func perform(_ operation: @escaping @MainActor () async throws -> Void) {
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
      }
      do { try await operation() } catch { self.problem(error) }
      await self.review()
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
  /// HID write.
  public func cancel() { if !flashing || flashCancellable { action?.cancel() } }

  /// G161 Flash `firmware` into `device`. Pins the update synchronously, so nothing can
  /// switch away while it waits for the gate; holds the gate's lease for the whole transfer.
  /// Returns false when another action runs.
  @discardableResult
  public func flash(
    _ firmware: Firmware, to device: HIDPrinter,
    progress: @escaping @MainActor (Updater.Phase) -> Void = { _ in },
    ended: @escaping @MainActor (Bool) -> Void = { _ in }
  ) -> Bool {
    guard !blocked else { return false }
    perform { [self] in
      var succeeded = false
      defer { ended(succeeded) }
      // The flash holds the gate throughout: POS Printer Test is refused until it ends.
      let lease = try await gate.begin(GateActivity(.g80, L("Firmware Upgrade")))
      defer { gate.end(lease) }
      try Task.checkCancellation()
      guard await hidDiscover() == [device] else { throw G80Error.target }
      try Task.checkCancellation()
      let link = hidTransport(device)
      await link.setTrafficLog(connection.log)
      let updater = Updater(link, inputSize: device.inputSize, outputSize: device.outputSize, delay: updaterDelay)
      try await updater.flash(firmware) { phase in
        await MainActor.run {
          // The first HID write follows; from here the update must run to the end.
          if phase == .options { self.flashCancellable = false }
          progress(phase)
        }
      }
      alert = L("Upgrade completed. Close the print head.")
      succeeded = true
    }
    flashing = true
    flashCancellable = true
    return true
  }

  /// A session on the printer the shared bar resolves to now.
  public func session(_ kind: Interface, sensitive: Bool = false) async throws -> Session {
    try await session(kind, sensitive: sensitive, pinned: kind == .usb ? usbDevice() : nil)
  }

  /// A session on `kind`; USB opens only `pinned`, the attach resolved when the work was
  /// accepted, and refuses if that attach is gone.
  public func session(_ kind: Interface, sensitive: Bool = false, pinned: USBPrinter?) async throws -> Session {
    let link: any PrinterTransport
    switch kind {
    case .serial:
      guard connection.serialDevices.contains(where: { $0.path == connection.serialPath }) else {
        throw G80Error.target
      }
      link = connection.transportFactory(
        .serial(path: connection.serialPath, configuration: connection.serialConfiguration))
    case .usb:
      guard let device = pinned, isPresent(device) else { throw G80Error.target }
      link = connection.transportFactory(.usb(device))
    case .ethernet:
      _ = try G80.ipv4(connection.host)
      link = connection.transportFactory(.tcp(host: connection.host, port: 9100, connectTimeout: .seconds(2)))
    }
    if !sensitive { await link.setTrafficLog(connection.log) }
    let printer = Session(
      link, kind: kind, timeout: kind == .serial ? .milliseconds(500) : .seconds(2))
    if busy { opened.append(printer) }
    return printer
  }

  /// The USB printer an action started now would use; an any-printer choice resolves to one.
  public func usbDevice() -> USBPrinter? {
    if let resolveUSB { return resolveUSB() }
    return connection.printers.first { $0.id == connection.usbID }
  }

  private func isPresent(_ device: USBPrinter) -> Bool {
    usbPresent?(device) ?? connection.printers.contains(device)
  }

  /// Run one action on the shared bar's printer. The interface and, for USB, the concrete
  /// attach are fixed now, when the action is accepted, not when the gate admits it.
  /// The destination work accepted now goes to: inside a confirmed action, the one its
  /// alert captured when it opened; otherwise the shared bar's.
  private func accepted() -> (kind: Interface, device: USBPrinter?, key: String) {
    if let pin = DestinationPin.current { return (pin.g80Kind, pin.g80Device, pin.g80Key) }
    let kind = target
    return (kind, kind == .usb ? usbDevice() : nil, destinationKey)
  }

  /// `admitted` runs once the gate admits the action, before anything is opened; it may
  /// refuse by throwing. The action is refused, sending nothing, if the printer changed
  /// since it was accepted.
  public func run(
    sensitive: Bool = false, admitted: @escaping @MainActor () throws -> Void = {},
    _ operation: @escaping @MainActor (Session) async throws -> Void
  ) {
    let (kind, device, key) = accepted()
    perform { [self] in
      if let other = gate.waitingFor(.g80) { notice = GateText.waiting(other) }
      try await gate.run(.g80) {
        notice = nil
        try admitted()
        guard destinationKey == key else { throw SelectionChanged() }
        do {
          try await operation(session(kind, sensitive: sensitive, pinned: device))
          lights[kind] = true
        } catch {
          lights[kind] = false
          throw error
        }
      }
    }
  }

  /// Restart the printer the shared bar names now.
  public func restart() {
    let (kind, device, key) = accepted()
    perform { [self] in
      try await gate.run(.g80) {
        guard destinationKey == key else { throw SelectionChanged() }
        try await session(kind, pinned: device).send([G80.restart])
        lights = [:]
      }
    }
  }

  // G010–G013 Each checked link is independent of the feed/cut destination. The USB attach
  // and the feed/cut destination are fixed when the test is accepted.
  public func testInterfaces() {
    let (feed, pinned, _) = accepted()
    let device = feed == .usb ? pinned : usbDevice()
    perform { [self] in try await gate.run(.g80) { try await interfaceTest(feed: feed, device: device) } }
  }

  private func interfaceTest(feed: Interface, device: USBPrinter?) async throws {
    var failures: [String] = []
    for kind in Interface.allCases where tests.contains(kind) {
      do {
        try await session(kind, pinned: device).test()
        lights[kind] = true
      } catch {
        lights[kind] = false
        failures.append(kind.label + " · " + explanation(error))
      }
    }
    try Task.checkCancellation()
    do { try await session(feed, pinned: device).feedAndCut() } catch { failures.append(explanation(error)) }
    if !failures.isEmpty { alert = failures.joined(separator: "\n") }
  }

  private func explanation(_ error: Error) -> String {
    switch error {
    case let error as GateBusyError: return GateText.refusal(error)
    case is DestinationChanged: return L("The printer changed after its settings were read. Read them again.")
    case is SelectionChanged: return L("The printer selection changed before this command was sent. Nothing was sent.")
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

  // MARK: Read state follows the printer

  /// Identity of the printer the next action would reach.
  public var destinationKey: String { "\(target.label) " + (destinationKeys()[target] ?? "") }

  /// Whether Write selected may send now: every field it would send was read from this very
  /// printer or loaded from a profile.
  public var canWriteSelected: Bool { covers(form, for: destinationKey) }

  /// Whether every field `form` would send in a batch has a source valid for `key`.
  private func covers(_ form: Parameters, for key: String) -> Bool {
    let fields = Parameter.allCases.filter(form.sends)
    return !fields.isEmpty && fields.allSatisfy { sources[$0] == .profile || sources[$0] == .printer(key) }
  }

  /// The destination may have changed: clear what belongs to another printer. Each
  /// interface's light goes when its own target changes; what was read (settings and the
  /// form values read from the previous printer, identity, status, counters) goes when the
  /// effective printer changes. Values loaded from a profile stay.
  public func destinationMayHaveChanged() {
    let keys = destinationKeys()
    for kind in Interface.allCases where shownKeys[kind] != keys[kind] && lights[kind] != nil {
      lights[kind] = nil
    }
    shownKeys = keys
    let key = destinationKey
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
    if status != nil { status = nil }
    if !counters.isEmpty { counters = [:] }
    if !timing && !live.isEmpty { live = "" }
  }

  /// The form no longer matches what a printer holds (another printer, or a loaded profile).
  public func invalidateRead() {
    read = false
    readKey = nil
  }

  struct DestinationChanged: Error {}
  /// The printer changed after an action was accepted; nothing was sent.
  struct SelectionChanged: Error {}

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
  public func readSelected() {
    run { [self] printer in
      invalidateRead()
      let key = destinationKey
      let result = try await printer.readSelected(form)
      guard destinationKey == key else { throw DestinationChanged() }
      form = result.form
      for field in Parameter.allCases where result.form.includes(field) && !result.rejected.contains(field) {
        sources[field] = .printer(key)
      }
      read = result.rejected.isEmpty
      readKey = read ? key : nil
      if !read {
        alert = L("Unexpected printer reply") + " · " + result.rejected.map { L($0.label) }.joined(separator: ", ")
      }
    }
  }

  // G038 Write the selected settings back: only fields read from this very printer or
  // loaded from a profile. The values and the printer are fixed when clicked and checked
  // again when the write gets its turn.
  public func writeSelected() {
    let key = accepted().key
    let snapshot = form
    guard covers(snapshot, for: key) else {
      alert = L("The printer changed after its settings were read. Read them again.")
      invalidateRead()
      return
    }
    run(admitted: { [self] in
      guard destinationKey == key, covers(snapshot, for: key) else {
        invalidateRead()
        throw DestinationChanged()
      }
    }) { [self] printer in
      try await write(nil, snapshot, to: printer)
    }
  }

  /// Write one setting, or every selected one. The values and the printer are fixed now.
  public func write(_ field: Parameter?) {
    let key = accepted().key
    let snapshot = form
    run(admitted: { [self] in
      guard destinationKey == key else { throw DestinationChanged() }
    }) { [self] printer in
      try await write(field, snapshot, to: printer)
    }
  }

  /// G156 Factory default with the selected settings, fixed when clicked.
  public func factoryDefault() {
    let key = accepted().key
    let snapshot = form
    run(admitted: { [self] in
      guard destinationKey == key else { throw DestinationChanged() }
    }) { [self] printer in
      var form = snapshot
      try await printer.factory(form.writes())
      if form.mac != snapshot.mac { self.form.mac = form.mac }
    }
  }

  private func write(_ field: Parameter?, _ values: Parameters, to printer: Session) async throws {
    var snapshot = values
    let packets = try field.map { [try snapshot.write($0)] } ?? snapshot.writes()
    try await printer.send(packets)
    // Only a generated MAC changes the form; edits made meanwhile stay.
    if snapshot.mac != values.mac { form.mac = snapshot.mac }
    if field == .bits || (field == nil && snapshot.sends(.bits)) {
      alert = L("Check the host baud after changing DIP settings.")
    }
  }

  // G015–G016, G154–G155 Main and factory panels bind to the same values.
  public func identify() {
    run { [self] printer in
      let info = try await Identity(printer.query(G80.identity, length: 70))
      serial = info.serial.replacingOccurrences(of: "\0", with: "")
      model = info.model.replacingOccurrences(of: "\0", with: "")
    }
  }

  public func writeSerial() {
    run { [self] printer in
      try await printer.send([G80.serial(serial, encoding: encoding)])
      serial = ""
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

  // G032–G034, G165–G166 Both timers share one serialized loop. No queued ticks.
  public func toggleTimer(send: Bool) {
    guard !stopping else { return }
    do {
      if send {
        if !repeating {
          sendEvery = try G80.interval(interval)
          _ = try transfer()
          nextSend = .now + sendEvery
        }
        repeating.toggle()
      } else {
        monitoring.toggle()
        live = ""
        nextTick = .now + .seconds(1)
      }
      if !timing {
        stopping = true
        timer?.cancel()
        return
      }
      guard timer == nil else { return }
      // The interface and USB attach are fixed now, so unplugging it while the loop waits
      // for the gate stops the loop instead of moving it to another printer.
      let (kind, device, _) = accepted()
      timerKind = kind
      timerDevice = device
      timer = Task { await timerLoop(kind: kind, device: timerDevice) }
    } catch { problem(error) }
  }

  private func timerLoop(kind: Interface, device: USBPrinter?) async {
    var printer: Session?
    var lease: GateLease?
    defer {
      if let lease { gate.end(lease) }
      timerDevice = nil
      timerKind = nil
      timer = nil
      stopping = false
      monitoring = false
      repeating = false
      live = ""
    }
    do {
      // Both timers hold the gate for their whole run, so the other tool cannot send between ticks.
      lease = try await gate.begin(GateActivity(.g80, L(monitoring ? "Status monitor" : "Timed send")))
      let link = try await session(kind, pinned: device)
      printer = link
      while timing {
        try Task.checkCancellation()
        if monitoring && nextTick <= .now {
          let current = try await link.tick()
          if monitoring { live = current.label }
          lights[kind] = true
          nextTick = .now + .seconds(1)
        }
        if repeating && nextSend <= .now {
          try await link.timedSend(transfer())
          lights[kind] = true
          nextSend = .now + sendEvery
        }
        let wake = min(monitoring ? nextTick : nextSend, repeating ? nextSend : nextTick)
        try await Task.sleep(until: min(wake, .now + .milliseconds(50)), clock: .continuous)
      }
    } catch {
      if !Task.isCancelled {
        if !(error is GateBusyError) { lights[kind] = false }
        problem(error)
      }
    }
    await printer?.stop()
  }

  /// Stop both timers, for example when their USB printer is unplugged.
  public func stopTimers() {
    guard timing, !stopping else { return }
    stopping = true
    timer?.cancel()
  }

  /// Cancel the running action (unless flashing) and both timers, and wait until they ended
  /// and closed their links.
  public func stopAll() async {
    let timer = self.timer
    let action = self.action
    stopTimers()
    cancel()
    await timer?.value
    if !flashing { await action?.value }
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

/// Where a G80 form value came from.
public enum FieldSource: Equatable, Sendable {
  /// Read from the printer with this destination key.
  case printer(String)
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
