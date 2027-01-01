import Foundation
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore

// MARK: - What an operation is accepted under

/// One thing the app resolves to at most one printer at a time.
public enum PrinterSlot: Hashable, Sendable, CaseIterable {
  /// The connection type the bar selects.
  case kind
  /// The bar's USB choice, resolved to one attach.
  case usb
  /// The bar's printer IP.
  case network
  /// The bar's serial port with its line settings.
  case serial
  /// The hex console's open connection.
  case console
  /// The one firmware bootloader present.
  case bootloader
}

/// What a slot resolves to now. An operation records these values when it is accepted and
/// is refused when a live value differs. Listing the same attach again gives an equal value;
/// another attach (session or registry entry), host, port or line setting does not.
public enum PrinterAddress: Equatable, Sendable {
  case kind(TransportKind)
  case usb(USBPrinter)
  case network(host: String)
  case serial(path: String, configuration: SerialConfiguration)
  case console(connection: UInt64)
  case bootloader(HIDPrinter)
}

/// The printer the bar selects: the key that read results are attributed to.
public struct DestinationKey: Equatable, Sendable {
  /// The connection type.
  public let kind: TransportKind
  /// The printer that type resolves to, if any.
  public let address: PrinterAddress?
}

/// Where an operation's transport is opened. Fixed when the operation is accepted and never
/// resolved again from live state.
public enum PrinterDestination: Equatable, Sendable {
  /// One attach of a USB printer.
  case usb(USBPrinter)
  /// Raw TCP. A nil connect timeout uses the transport's default.
  case tcp(host: String, port: UInt16, connectTimeout: Duration?)
  /// A serial port with its line settings.
  case serial(path: String, configuration: SerialConfiguration)
  /// One attach of a firmware bootloader, by registry entry.
  case hid(HIDPrinter)
  /// The hex console's connection with this ID.
  case console(connection: UInt64)
  /// A UDP datagram (Auto Set IP's Save).
  case datagram(host: String, port: UInt16)
}

// MARK: - What an operation does

/// Bytes for POS Printer Test's link, in order, with their pauses.
public struct POSPayload: Sendable {
  /// The writes.
  public let steps: [POSStep]
  /// The status line after every byte was written.
  public let success: String?
  /// What changes in the app once the printer received every byte.
  public let effect: POSEffect
}

/// A change the app makes only after the printer received an operation's bytes.
public enum POSEffect: Sendable, Equatable {
  case none
  /// Set New IP: the printer now answers at this address.
  case printerIP(IPv4Octets)
  /// A DIP sheet's value, stored for the next time the sheet opens.
  case dipSwitch(DIPModel, UInt8)
}

/// Everything the app can send to a printer. Each case holds the exact bytes or the fully
/// resolved arguments they are built from.
public enum PrinterCommand: Sendable {
  case pos(POSPayload)
  case g80(G80Command)
  /// Open the hex console's connection. No bytes.
  case consoleConnect
  /// One console write.
  case consoleWrite(Data)
  case firmware(Firmware)
  /// Net Monitor's status polls.
  case netMonitor
  /// Auto Set IP's Save packet.
  case autoIPSave(Data)
}

/// What happens to a reply.
public enum ReplyHandling: Sendable, Equatable {
  /// Nothing is read back, or only an acknowledgement.
  case none
  /// Printer-derived values are shown only while the operation's ``DestinationKey`` is
  /// still the bar's; otherwise they are dropped.
  case attributed
}

/// One write accepted by the user: built when the button is clicked, or when the
/// confirmation opens, and never changed. It holds the destination, what that destination
/// was accepted under, the exact bytes or resolved arguments, the reply handling and the
/// summary the confirmation shows, which is derived from the same arguments as the bytes.
///
/// Only ``PrinterDispatch`` creates operations, and every path that writes to a printer takes
/// one. See “Write paths” in `docs/architecture.md`.
public struct PrinterOperation: Sendable, Identifiable, PrinterConfirmable {
  public let id: UInt64
  /// The gate owner it runs as.
  public let owner: GateOwner
  /// The bytes or resolved arguments.
  public let command: PrinterCommand
  /// Where its transport opens.
  public let destination: PrinterDestination
  /// G80's interface test: the other interfaces it probes, resolved with the destination.
  public let probes: [Interface: PrinterDestination]
  /// The bar's printer when it was accepted, for operations that follow the bar.
  public let key: DestinationKey?
  /// The values shown before sending, credentials redacted.
  public let detail: String?
  /// The printer named in the confirmation.
  public let destinationName: String
  /// Kept out of the traffic log (a Wi-Fi password).
  public let sensitive: Bool
  /// The window session it was accepted in.
  let session: UInt64
  /// Every slot it depends on, with its value then.
  let accepted: [PrinterSlot: PrinterAddress]

  /// What happens to its reply.
  public var reply: ReplyHandling {
    if case .g80(let command) = command, command.readsBack { return .attributed }
    return .none
  }

  public var confirmationDetail: String? { detail }
  public var confirmationDestination: String? { destinationName }

  fileprivate init(id: UInt64, owner: GateOwner, command: PrinterCommand, destination: PrinterDestination,
                   probes: [Interface: PrinterDestination], key: DestinationKey?, detail: String?, destinationName: String,
                   sensitive: Bool, session: UInt64, accepted: [PrinterSlot: PrinterAddress]) {
    self.id = id
    self.owner = owner
    self.command = command
    self.destination = destination
    self.probes = probes
    self.key = key
    self.detail = detail
    self.destinationName = destinationName
    self.sensitive = sensitive
    self.session = session
    self.accepted = accepted
  }
}

/// Why an accepted operation was not sent. Nothing was opened or written.
public enum OperationRefused: Error, Equatable, Sendable {
  /// The printer it was accepted for is no longer the one selected.
  case destinationChanged
  /// The window closed after it was accepted.
  case windowClosed
  /// Nothing usable is selected.
  case noPrinter
}

// MARK: - The single dispatch

/// The only owner of the app's transports and POS link. Operations are created here from
/// the live selection, and every write passes ``admit(_:)`` after gate admission and
/// immediately before its transport is opened or written. Views and models get no
/// transport factory, link or connection they could write to with live state.
@MainActor public final class PrinterDispatch {
  /// The connection gate every write to the selected printer goes through.
  public let gate: PortGate
  let log: TrafficLog
  private let posLink: POSLink
  private let posFactory: POSTransportFactory
  private let deviceFactory: DeviceTransportFactory
  /// The firmware bootloaders present, for the flash's check.
  var hidDiscover: @Sendable () async -> [HIDPrinter] = { await HIDTransport.discover() }
  /// The transport for one bootloader attach. The system's opens only that registry entry.
  var hidTransport: @Sendable (HIDPrinter) -> any PrinterTransport = { device in
    HIDTransport(device: device, reportID: 1, reportSize: device.outputSize)
  }
  /// The window session: closing the window starts a new one, which refuses everything
  /// accepted before.
  public private(set) var session: UInt64 = 0
  /// True while the window closes.
  public private(set) var closing = false
  private var nextID: UInt64 = 0
  private var consolePermit: (connection: UInt64, data: Data)?
  /// What each slot resolves to now. Set by ``AppModel``.
  var resolve: @MainActor (PrinterSlot) -> PrinterAddress? = { _ in nil }
  /// The name confirmations give a printer. Set by ``AppModel``.
  var name: @MainActor (DestinationKey) -> String = { _ in "" }
  /// The POS connect timeout for a network destination. Set by ``AppModel``.
  var posConnectTimeout: @MainActor () -> Duration = { .seconds(1) }
  /// Serial ports present, for G80's refusal of a missing port. Set by ``AppModel``.
  var serialPresent: @MainActor (String) -> Bool = { _ in true }

  init(gate: PortGate, log: TrafficLog, posFactory: @escaping POSTransportFactory,
       deviceFactory: @escaping DeviceTransportFactory) {
    self.gate = gate
    self.log = log
    self.posFactory = posFactory
    self.deviceFactory = deviceFactory
    posLink = POSLink(factory: posFactory, log: log)
    let link = posLink
    // Another owner's work closes the port POS keeps open between sends.
    gate.setReleaser(.pos) { await link.close() }
  }

  // MARK: Live selection

  /// The bar's printer now.
  public var currentKey: DestinationKey {
    let kind: TransportKind
    if case .kind(let value)? = resolve(.kind) { kind = value } else { kind = .usb }
    return DestinationKey(kind: kind, address: Self.slot(for: kind).flatMap(resolve))
  }

  static func slot(for kind: TransportKind) -> PrinterSlot? {
    switch kind {
    case .usb: return .usb
    case .tcp: return .network
    case .serial: return .serial
    default: return nil
    }
  }

  static func slot(for interface: Interface) -> PrinterSlot {
    switch interface {
    case .usb: return .usb
    case .ethernet: return .network
    case .serial: return .serial
    }
  }

  // MARK: Acceptance

  private func make(_ command: PrinterCommand, owner: GateOwner, destination: PrinterDestination,
                    probes: [Interface: PrinterDestination] = [:], key: DestinationKey?, detail: String?, name: String,
                    sensitive: Bool = false, accepted: [PrinterSlot: PrinterAddress]) -> PrinterOperation {
    nextID += 1
    return PrinterOperation(id: nextID, owner: owner, command: command, destination: destination, probes: probes, key: key,
                            detail: detail, destinationName: name, sensitive: sensitive, session: session,
                            accepted: accepted)
  }

  /// Accept work for the bar's printer, resolved now. `route` turns the printer into the
  /// destination the tool opens (for example port 9100, or the admin port 4000).
  func acceptSelected(_ command: PrinterCommand, owner: GateOwner, detail: String?, sensitive: Bool = false,
                      route: (PrinterAddress) -> PrinterDestination?) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    let key = currentKey
    guard let address = key.address, let slot = Self.slot(for: key.kind), let destination = route(address) else {
      throw OperationRefused.noPrinter
    }
    return make(command, owner: owner, destination: destination, key: key, detail: detail, name: name(key),
                sensitive: sensitive, accepted: [.kind: .kind(key.kind), slot: address])
  }

  /// Accept G80's interface test: the feed destination and each checked interface's printer,
  /// all resolved now.
  func acceptInterfaceTest(_ command: G80Command, interfaces: Set<Interface>) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    let key = currentKey
    guard let address = key.address, let slot = Self.slot(for: key.kind), let feed = g80Route(address) else {
      throw OperationRefused.noPrinter
    }
    var accepted: [PrinterSlot: PrinterAddress] = [.kind: .kind(key.kind), slot: address]
    var probes: [Interface: PrinterDestination] = [:]
    for interface in interfaces {
      let probeSlot = Self.slot(for: interface)
      guard let probe = resolve(probeSlot), let destination = g80Route(probe) else { continue }
      accepted[probeSlot] = probe
      probes[interface] = destination
    }
    return make(.g80(command), owner: .g80, destination: feed, probes: probes, key: key, detail: nil, name: name(key),
                accepted: accepted)
  }

  /// Accept work for a destination that does not follow the bar (a typed address, the
  /// monitor IP, a bootloader). `accepted` names what it still depends on.
  func acceptExplicit(_ command: PrinterCommand, owner: GateOwner, destination: PrinterDestination, name: String,
                      detail: String?, accepted: [PrinterSlot: PrinterAddress] = [:]) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    return make(command, owner: owner, destination: destination, key: nil, detail: detail, name: name, accepted: accepted)
  }

  /// Accept one console write on the connection open now.
  func acceptConsoleWrite(_ data: Data, endpoint: String?) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    guard case .console(let connection)? = resolve(.console) else { throw OperationRefused.noPrinter }
    return make(.consoleWrite(data), owner: .console, destination: .console(connection: connection), key: nil,
                detail: data.hexString, name: endpoint ?? "", accepted: [.console: .console(connection: connection)])
  }

  /// POS Printer Test's destination for a printer: port 9100 over the network.
  func posRoute(_ address: PrinterAddress) -> PrinterDestination? {
    switch address {
    case .usb(let printer): return printer.hasAttachIdentity ? .usb(printer) : nil
    case .network(let host): return IPv4Octets(host) == nil ? nil : .tcp(host: host, port: LANTools.printPort, connectTimeout: posConnectTimeout())
    case .serial(let path, let configuration): return .serial(path: path, configuration: configuration)
    default: return nil
    }
  }

  /// G80 Utility's destination for a printer: port 9100 with a 2 s connect timeout, the serial
  /// port with G80's line settings (DTR and RTS on) if it is present.
  func g80Route(_ address: PrinterAddress) -> PrinterDestination? {
    switch address {
    case .usb(let printer): return printer.hasAttachIdentity ? .usb(printer) : nil
    case .network(let host): return (try? G80.ipv4(host)) == nil ? nil : .tcp(host: host, port: 9100, connectTimeout: .seconds(2))
    case .serial(let path, let configuration):
      guard serialPresent(path) else { return nil }
      return .serial(path: path, configuration: SerialConfiguration(baud: configuration.baud, flow: configuration.flow,
                                                                    dtr: true, rts: true))
    default: return nil
    }
  }

  /// The hex console's destination for a printer: port 9100, the serial port with DTR and
  /// RTS on.
  func consoleRoute(_ address: PrinterAddress) -> PrinterDestination? {
    switch address {
    case .usb(let printer): return printer.hasAttachIdentity ? .usb(printer) : nil
    case .network(let host):
      let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
      return host.isEmpty ? nil : .tcp(host: host, port: 9100, connectTimeout: nil)
    case .serial(let path, let configuration):
      return .serial(path: path, configuration: SerialConfiguration(baud: configuration.baud, flow: configuration.flow,
                                                                    dtr: true, rts: true))
    default: return nil
    }
  }

  // MARK: The check

  /// The one check every write passes: after gate admission, immediately before its
  /// transport is opened or written. Refuses when the window closed since the operation was
  /// accepted, or when any slot it depends on now resolves to something else.
  func admit(_ operation: PrinterOperation) async throws {
    try Task.checkCancellation()
    guard !closing, operation.session == session else { throw OperationRefused.windowClosed }
    for (slot, address) in operation.accepted {
      let live: PrinterAddress?
      if slot == .bootloader {
        let present = await hidDiscover()
        live = present.count == 1 && present[0].registryEntryID != nil ? .bootloader(present[0]) : nil
        guard !closing, operation.session == session else { throw OperationRefused.windowClosed }
      } else {
        live = resolve(slot)
      }
      guard live == address else { throw OperationRefused.destinationChanged }
    }
  }

  // MARK: Writers

  /// A transport for the operation's destination, or one of its probes. Every open runs
  /// ``admit(_:)`` first, so a session that opens per transaction is checked each time, and
  /// the underlying port is created only once the check passed.
  func transport(for operation: PrinterOperation, at destination: PrinterDestination? = nil) throws -> any PrinterTransport {
    try recipe(for: operation, at: destination).make()
  }

  private func recipe(for operation: PrinterOperation, at destination: PrinterDestination? = nil) throws -> TransportRecipe {
    let target = destination ?? operation.destination
    guard target == operation.destination || operation.probes.values.contains(target) else {
      throw OperationRefused.destinationChanged
    }
    let make: @Sendable () -> any PrinterTransport
    switch (operation.owner, target) {
    case (.pos, .tcp(let host, let port, let timeout)):
      let factory = posFactory
      make = { factory(.net(host: host, port: port, connectTimeout: timeout ?? .seconds(1))) }
    case (_, .usb(let printer)):
      let factory = deviceFactory
      make = { factory(.usb(printer)) }
    case (_, .tcp(let host, let port, let timeout)):
      let factory = deviceFactory
      make = { factory(.tcp(host: host, port: port, connectTimeout: timeout)) }
    case (_, .serial(let path, let configuration)):
      let factory = deviceFactory
      make = { factory(.serial(path: path, configuration: configuration)) }
    default: throw OperationRefused.noPrinter
    }
    var guardWrite: (@Sendable (Data) async throws -> Void)?
    if case .consoleConnect = operation.command {
      guardWrite = { [weak self] data in
        guard let self, await self.takeConsolePermit(data) else { throw OperationRefused.destinationChanged }
      }
    }
    return TransportRecipe(endpoint: Self.endpoint(target), build: make, admit: { [weak self] in
      guard let self else { throw OperationRefused.windowClosed }
      try await self.admit(operation)
    }, guardWrite: guardWrite)
  }

  /// The endpoint a destination's transport reports.
  nonisolated static func endpoint(_ destination: PrinterDestination) -> TransportEndpoint {
    switch destination {
    case .usb(let printer):
      let id = String(format: "%08X", printer.locationID)
      return TransportEndpoint(kind: .usb, id: id, displayName: "USB " + id)
    case .tcp(let host, let port, _):
      return TransportEndpoint(kind: .tcp, id: "\(host):\(port)", displayName: "\(host):\(port)")
    case .serial(let path, _):
      let name = (path as NSString).lastPathComponent
      return TransportEndpoint(kind: .serial, id: path, displayName: name)
    case .hid(let device):
      return TransportEndpoint(kind: .hid, id: String(format: "%08X", device.locationID ?? 0), displayName: device.product ?? "HID")
    case .console(let connection):
      return TransportEndpoint(kind: .mock, id: String(connection), displayName: String(connection))
    case .datagram(let host, let port):
      return TransportEndpoint(kind: .tcp, id: "\(host):\(port)", displayName: "\(host):\(port)")
    }
  }

  /// Send a POS operation through the link's queue. The link runs ``admit(_:)`` when the
  /// request's turn comes, before it reuses or opens a port, and opens exactly the
  /// operation's destination.
  func sendPOS(_ operation: PrinterOperation) async throws -> Int {
    guard case .pos(let payload) = operation.command, let target = posTarget(operation.destination) else {
      throw OperationRefused.noPrinter
    }
    let request = POSRequest(target: target) { [weak self] in
      guard let self else { throw OperationRefused.windowClosed }
      try await self.admit(operation)
    }
    return try await posLink.send(payload.steps, to: request)
  }

  private func posTarget(_ destination: PrinterDestination) -> POSTarget? {
    switch destination {
    case .usb(let p):
      return .usb(locationID: p.locationID, interfaceNumber: p.interfaceNumber, sessionID: p.sessionID,
                  registryEntryID: p.registryEntryID)
    case .tcp(let host, let port, let timeout): return .net(host: host, port: port, connectTimeout: timeout ?? .seconds(1))
    case .serial(let path, let configuration): return .serial(path: path, configuration: configuration)
    default: return nil
    }
  }

  /// The bootloader's transport for a firmware operation, after ``admit(_:)``: the
  /// bootloader present must be the one attach the operation names. The transport itself
  /// opens only that registry entry.
  func firmwareTransport(_ operation: PrinterOperation) async throws -> any PrinterTransport {
    guard case .firmware = operation.command, case .hid(let device) = operation.destination,
          device.registryEntryID != nil, operation.accepted[.bootloader] == .bootloader(device) else {
      throw OperationRefused.noPrinter
    }
    try await admit(operation)
    let link = hidTransport(device)
    await link.setTrafficLog(log)
    return link
  }

  /// Open the console's connection for a connect operation. Writes on it need a permit
  /// that only ``writeConsole(_:on:)`` issues.
  func connectConsole(_ operation: PrinterOperation, on connection: PrinterConnection) async throws {
    guard case .consoleConnect = operation.command else { throw OperationRefused.noPrinter }
    try await admit(operation)
    await connection.connect(try transport(for: operation))
  }

  /// One console write, after ``admit(_:)``, on the connection it was accepted for.
  func writeConsole(_ operation: PrinterOperation, on connection: PrinterConnection) async throws {
    guard case .consoleWrite(let data) = operation.command, case .console(let id) = operation.destination else {
      throw OperationRefused.noPrinter
    }
    try await admit(operation)
    consolePermit = (id, data)
    defer { consolePermit = nil }
    await connection.write(data, connection: id)
  }

  private func takeConsolePermit(_ data: Data) -> Bool {
    guard let permit = consolePermit, permit.data == data else { return false }
    consolePermit = nil
    return true
  }

  /// Auto Set IP's Save, after ``admit(_:)``: one datagram with the packet the operation holds.
  func sendDatagram(_ operation: PrinterOperation, exchange: DatagramExchange) async throws {
    guard case .autoIPSave(let packet) = operation.command, case .datagram(let host, let port) = operation.destination else {
      throw OperationRefused.noPrinter
    }
    try await admit(operation)
    log.append(.sent, packet, note: "UDP \(host):\(port)")
    try await AutoIP.save(packet, exchange: exchange, host: host, port: port)
  }

  /// Net Monitor's transports: a new one per reconnect, each running ``admit(_:)`` before
  /// it opens. The loop's own target is ignored: the operation's destination is used.
  func monitorFactory(_ operation: PrinterOperation) -> POSTransportFactory {
    guard case .netMonitor = operation.command, let recipe = try? recipe(for: operation) else {
      return { _ in RefusedTransport() }
    }
    return { _ in recipe.make() }
  }

  /// Connect test: opens and closes TCP connections, writes nothing.
  func connectTest(host: String, timeout: Duration) async -> Bool {
    await LANTools.connectTest(host: host, timeout: timeout, factory: posFactory)
  }

  // MARK: Window

  /// The window closes: everything accepted so far is refused from now on, wherever it waits.
  func beginClosing() {
    closing = true
    session += 1
  }

  /// The window opened again.
  func reopen() { closing = false }

  /// Close the POS link's held port, after the sends queued before.
  func closePOSPort() async { await posLink.close() }

  /// Calls running or waiting in the POS link's queue.
  var posQueuedCalls: Int { get async { await posLink.queuedCalls } }
}

/// How to make an operation's transport, away from the main actor.
private struct TransportRecipe: Sendable {
  let endpoint: TransportEndpoint
  let build: @Sendable () -> any PrinterTransport
  let admit: @Sendable () async throws -> Void
  let guardWrite: (@Sendable (Data) async throws -> Void)?

  func make() -> any PrinterTransport {
    AdmittedTransport(endpoint: endpoint, make: build, admit: admit, guardWrite: guardWrite)
  }
}

/// A transport made for one operation. Every open runs the operation's check first, and
/// every write the optional guard, so nothing is opened or written for a stale operation.
private actor AdmittedTransport: PrinterTransport {
  nonisolated let endpoint: TransportEndpoint
  private let make: @Sendable () -> any PrinterTransport
  private var inner: (any PrinterTransport)?
  private let admit: @Sendable () async throws -> Void
  private let guardWrite: (@Sendable (Data) async throws -> Void)?
  private var opened = false
  private var log: TrafficLog?
  private var logChanged = false

  /// `make` runs only once the first open passed `admit`: nothing is created for a refused
  /// operation.
  init(endpoint: TransportEndpoint, make: @escaping @Sendable () -> any PrinterTransport,
       admit: @escaping @Sendable () async throws -> Void, guardWrite: (@Sendable (Data) async throws -> Void)?) {
    self.endpoint = endpoint
    self.make = make
    self.admit = admit
    self.guardWrite = guardWrite
  }

  var isOpen: Bool { opened }

  /// Run `body` on the inner transport, then note whether it is still open.
  private func forward<T>(_ body: (any PrinterTransport) async throws -> T) async throws -> T {
    guard let inner else { throw TransportError.notOpen }
    if logChanged {
      logChanged = false
      await inner.setTrafficLog(log)
    }
    do {
      let result = try await body(inner)
      opened = await inner.isOpen
      return result
    } catch {
      opened = await inner.isOpen
      throw error
    }
  }

  func open() async throws {
    try await admit()
    if inner == nil {
      let made = make()
      inner = made
      logChanged = false
      await made.setTrafficLog(log)
    }
    try await forward { try await $0.open() }
  }

  func close() async {
    await inner?.close()
    opened = false
  }

  func write(_ data: Data, options: WriteOptions) async throws {
    try await guardWrite?(data)
    try await forward { try await $0.write(data, options: options) }
  }

  func read(exactly count: Int, timeout: Duration) async throws -> Data {
    try await forward { try await $0.read(exactly: count, timeout: timeout) }
  }

  func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data {
    try await forward { try await $0.read(upTo: maxCount, timeout: timeout, interByteGap: interByteGap) }
  }

  func discardInput() async throws { try await forward { try await $0.discardInput() } }

  func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data {
    try await guardWrite?(request)
    return try await forward { try await $0.exchange(request, responseLength: responseLength, timeout: timeout) }
  }

  /// Applied to the underlying port when it is made, or before its next operation.
  func setTrafficLog(_ log: TrafficLog?) {
    self.log = log
    logChanged = inner != nil
  }
}

/// A transport that never opens, for an operation that could not be routed.
private actor RefusedTransport: PrinterTransport {
  nonisolated let endpoint = TransportEndpoint(kind: .mock, id: "refused", displayName: "—")
  var isOpen: Bool { false }
  func open() async throws { throw OperationRefused.noPrinter }
  func close() async {}
  func write(_ data: Data, options: WriteOptions) async throws { throw TransportError.notOpen }
  func read(exactly count: Int, timeout: Duration) async throws -> Data { throw TransportError.notOpen }
  func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data { throw TransportError.notOpen }
  func discardInput() async throws {}
  func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data { throw TransportError.notOpen }
  func setTrafficLog(_ log: TrafficLog?) {}
}
