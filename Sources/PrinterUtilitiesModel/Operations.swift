import AppKit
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
  /// A UDP datagram (Auto Set IP's Save), sent from the local interface chosen when it was
  /// accepted (nil: the system's choice, when none was chosen).
  case datagram(host: String, port: UInt16, interface: IPv4Interface?)
  /// A macOS print queue (Driver Print), by name.
  case spooler(queue: String)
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

  public init(steps: [POSStep], success: String?, effect: POSEffect) {
    self.steps = steps
    self.success = success
    self.effect = effect
  }
}

/// A change the app makes only after the printer received an operation's bytes.
public enum POSEffect: Sendable, Equatable {
  case none
  /// Set New IP: the printer now answers at this address.
  case printerIP(IPv4Octets)
  /// A DIP sheet's value, stored for the next time the sheet opens.
  case dipSwitch(DIPModel, UInt8)
}

/// Settings a printer stores together and Home writes as one packet, so a write of one
/// carries the others as they were read.
public enum SettingsGroup: Hashable, Sendable, CaseIterable {
  /// G80's software DIP switches with the baud.
  case dip
  /// G80's cut beep: on or off, duration and count.
  case cutBeep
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
  /// Driver Print: text submitted to a print queue, with its job title.
  case driverPrint(text: String, title: String)
  /// Driver Print's “Printer…”: the system print dialog for text, with its job title.
  case printDialog(text: String, title: String)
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
  /// The dispatch that accepted it. Another dispatch refuses it, even with equal sessions.
  let dispatcher: UInt64
  /// Every slot it depends on, with its value then.
  let accepted: [PrinterSlot: PrinterAddress]
  /// The change count of each group its bytes were built from (Home's composite writes).
  /// Refused when another write may have changed a group since.
  let basedOn: [SettingsGroup: UInt64]
  /// The physical endpoints it writes to (``PrinterDispatch/physical(_:)``), for the quarantine.
  let endpoints: Set<PhysicalEndpoint>
  /// The interruption count when it was accepted: an interrupted frame to one of its
  /// endpoints since then refuses it for good.
  let epoch: UInt64

  /// What happens to its reply.
  public var reply: ReplyHandling {
    if case .g80(let command) = command, command.readsBack { return .attributed }
    return .none
  }

  public var confirmationDetail: String? { detail }
  public var confirmationDestination: String? { destinationName }

  fileprivate init(id: UInt64, owner: GateOwner, command: PrinterCommand, destination: PrinterDestination,
                   probes: [Interface: PrinterDestination], key: DestinationKey?, detail: String?, destinationName: String,
                   sensitive: Bool, session: UInt64, dispatcher: UInt64, accepted: [PrinterSlot: PrinterAddress],
                   basedOn: [SettingsGroup: UInt64], endpoints: Set<PhysicalEndpoint>, epoch: UInt64) {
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
    self.dispatcher = dispatcher
    self.accepted = accepted
    self.basedOn = basedOn
    self.endpoints = endpoints
    self.epoch = epoch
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
  /// The network interface chosen for it is gone.
  case interfaceGone
  /// The print queue it was accepted for is not installed now, or no default is set.
  case queueUnavailable
  /// A frame to this printer stopped partway: it may be waiting for the rest. Nothing more is
  /// sent to it until the user confirms it was switched off and on.
  case restartNeeded
  /// It was accepted before a frame to its printer stopped partway. It is never sent, even
  /// after the restart was acknowledged: the user starts it again.
  case startAgain
  /// A frame to another printer (named) stopped partway. The app cannot tell whether a USB
  /// printer and a network address are one machine, so nothing is sent anywhere until that
  /// restart is acknowledged.
  case anotherRestartNeeded(String)
}

/// A physical endpoint an operation writes to: the key the quarantine compares and, for a USB
/// printer, the device, so another device at the same port can be told apart.
struct PhysicalEndpoint: Hashable, Sendable {
  /// ``PrinterDispatch/physical(_:)``.
  let match: String
  /// The USB printer, for a USB destination.
  let device: USBPrinter?
}

/// A physical endpoint whose last frame ended without every byte confirmed (and, over serial,
/// drained). Every write to it is refused until the user acknowledges the restart.
public struct Quarantine: Equatable, Sendable, Identifiable {
  /// The endpoint's ID: the USB location, host and port, or serial path.
  public let id: String
  /// The name the connection bar gives it.
  public let name: String
  /// The physical endpoint the check compares (``PrinterDispatch/physical(_:)``).
  let match: String
  /// The USB device the frame went to, to recognise a different device at that port.
  let device: USBPrinter?
}

/// What is stored of a quarantine so it survives a relaunch: enough to recognise the device.
private struct StoredQuarantine: Codable {
  var id: String
  var name: String
  var match: String
  var vendorID: UInt16?
  var productID: UInt16?
  var serialNumber: String?
  var product: String?
  var locationID: UInt32?
  var interfaceNumber: UInt8?

  init(_ entry: Quarantine) {
    id = entry.id
    name = entry.name
    match = entry.match
    if let device = entry.device {
      vendorID = device.vendorID
      productID = device.productID
      serialNumber = device.serialNumber
      product = device.product
      locationID = device.locationID
      interfaceNumber = device.interfaceNumber
    }
  }

  var entry: Quarantine {
    var device: USBPrinter?
    if let vendorID, let productID, let locationID {
      device = USBPrinter(vendorID: vendorID, productID: productID, serialNumber: serialNumber, product: product,
                          locationID: locationID, interfaceNumber: interfaceNumber ?? 0)
    }
    return Quarantine(id: id, name: name, match: match, device: device)
  }
}

/// Work that stopped after part of it reached the printer: `sent` of `total` steps were
/// written, then `reason` stopped the rest. Never reported as “nothing was sent”, nor as
/// success.
public struct PartialSend: Error, Sendable {
  /// Steps written.
  public let sent: Int
  /// Steps in the operation.
  public let total: Int
  /// Why it stopped.
  public let reason: any Error

  public init(sent: Int, total: Int, reason: any Error) {
    self.sent = sent
    self.total = total
    self.reason = reason
  }
}

/// macOS's print queues, for Driver Print. Tests substitute a fake: no job is submitted.
public struct DriverSpooler: Sendable {
  /// The installed queues.
  public var queues: @Sendable () async throws -> [String]
  /// The system default queue, nil when none is set.
  public var defaultQueue: @Sendable () async -> String?
  /// Submit text to a queue with a job title; returns the job receipt.
  public var submit: @Sendable (_ text: String, _ queue: String, _ title: String) async throws -> String
  /// Show the system print dialog for text, preselecting a queue (empty: the system's choice),
  /// with a job title. The user confirms or cancels it there.
  public var dialog: @MainActor @Sendable (_ text: String, _ queue: String, _ title: String) -> Void

  public init(queues: @escaping @Sendable () async throws -> [String], defaultQueue: @escaping @Sendable () async -> String?,
              submit: @escaping @Sendable (_ text: String, _ queue: String, _ title: String) async throws -> String,
              dialog: @escaping @MainActor @Sendable (_ text: String, _ queue: String, _ title: String) -> Void = { _, _, _ in }) {
    self.queues = queues
    self.defaultQueue = defaultQueue
    self.submit = submit
    self.dialog = dialog
  }

  /// `lpstat`, `lp` and the AppKit print dialog.
  public static let system = DriverSpooler(
    queues: { try await SpoolerPrinting.queues() }, defaultQueue: { await DriverTest.defaultQueue() },
    submit: { text, queue, title in try await SpoolerPrinting.text(text, queue: queue, title: title) },
    dialog: { text, queue, title in
      let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
      view.string = text
      view.font = NSFont.systemFont(ofSize: 12)
      let info = NSPrintInfo.shared.copy() as! NSPrintInfo
      if !queue.isEmpty, let printer = NSPrinter(name: queue) { info.printer = printer }
      let operation = NSPrintOperation(view: view, printInfo: info)
      operation.jobTitle = title
      operation.showsPrintPanel = true
      operation.run()
    })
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
  /// UDP for Auto Set IP's Save, from the interface the operation names.
  var datagrams: @Sendable (IPv4Interface?) -> DatagramExchange = { AutoIP.udpExchange(interface: $0) }
  /// The local interfaces present now, for the check of an Auto Set IP Save.
  var interfaces: @MainActor () -> [IPv4Interface] = { LANTools.localAddresses() }
  /// macOS's print queues, for Driver Print.
  var spooler: DriverSpooler = .system
  /// This dispatch's identity, recorded in every operation it accepts.
  let identity: UInt64
  private static var dispatchers: UInt64 = 0
  /// The window session: closing the window starts a new one, which refuses everything
  /// accepted before.
  public private(set) var session: UInt64 = 0
  /// True while the window closes, and for good once the app quits.
  public private(set) var closing = false
  /// Set once the app quits (``terminate()``) and never cleared.
  public private(set) var terminated = false
  private var nextID: UInt64 = 0
  /// The one console write allowed next: the transport it may go to and its bytes.
  private var consolePermit: (transport: UInt64, data: Data)?
  /// The console transport behind each connection the console opened.
  private var consoleTransports: [UInt64: UInt64] = [:]
  private var nextConsoleTransport: UInt64 = 0
  /// What each slot resolves to now. Set by ``AppModel``.
  var resolve: @MainActor (PrinterSlot) -> PrinterAddress? = { _ in nil }
  /// The name confirmations give a printer. Set by ``AppModel``.
  var name: @MainActor (DestinationKey) -> String = { _ in "" }
  /// The POS connect timeout for a network destination. Set by ``AppModel``.
  var posConnectTimeout: @MainActor () -> Duration = { .seconds(1) }
  /// Serial ports present, for G80's refusal of a missing port. Set by ``AppModel``.
  var serialPresent: @MainActor (String) -> Bool = { _ in true }
  /// Frames (NV definitions) being written now. Once started, a frame is sent to the end:
  /// Cancel, closing the window and quitting wait for it.
  public private(set) var framesRunning = 0
  private var frameWaiters: [CheckedContinuation<Void, Never>] = []
  /// Every quarantine not acknowledged yet, in the order recorded. Stored in ``store`` as
  /// soon as it changes, so a relaunch restores it before any work is admitted.
  private var records: [Quarantine] = []
  /// The USB printers discovery listed last; nil before the first listing.
  private var listed: [USBPrinter]?
  /// Where ``records`` are kept across launches.
  private let store: UserDefaults?
  private static let storeKey = "Quarantined endpoints"
  /// Physical endpoints whose last frame ended without every byte confirmed, and which may be
  /// present now: while any is, every operation is refused until ``acknowledgeRestart(_:)``. A
  /// USB quarantine whose port now holds a device proven to be another one is left out while
  /// its printer is not seen anywhere. See “Frames” in `docs/architecture.md`.
  public private(set) var quarantined: [Quarantine] = []
  /// The IDs of ``quarantined``.
  public var restartNeeded: [String] { quarantined.map(\.id) }
  /// Told when ``quarantined`` changes. Set by ``AppModel``.
  var restartChanged: @MainActor () -> Void = {}
  /// Interrupted frames so far, and the count at the last one per physical endpoint.
  /// Operations accepted before that count are refused for good.
  private var interruptions: UInt64 = 0
  private var interruptedAt: [String: UInt64] = [:]
  /// The printer behind each connection the console opened, as its connect operation routed it.
  private var consoleDestinations: [UInt64: PrinterDestination] = [:]
  /// How many admitted writes may have changed each group, and the last one that did. The
  /// app cannot tell whether a network address and a USB attach are the same printer, so a
  /// write to any printer counts.
  private var changes: [SettingsGroup: (count: UInt64, by: UInt64)] = [:]

  init(gate: PortGate, log: TrafficLog, posFactory: @escaping POSTransportFactory,
       deviceFactory: @escaping DeviceTransportFactory, store: UserDefaults? = nil) {
    self.gate = gate
    self.log = log
    self.store = store
    if let data = store?.data(forKey: Self.storeKey),
       let stored = try? JSONDecoder().decode([StoredQuarantine].self, from: data) {
      records = stored.map(\.entry)
      quarantined = records
    }
    self.posFactory = posFactory
    self.deviceFactory = deviceFactory
    Self.dispatchers += 1
    identity = Self.dispatchers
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
                    sensitive: Bool = false, accepted: [PrinterSlot: PrinterAddress],
                    basedOn: [SettingsGroup: UInt64] = [:], epoch: UInt64? = nil,
                    covers: [PrinterDestination] = []) throws -> PrinterOperation {
    let targets = [destination] + probes.values + covers
    // The network boundary takes numeric IPv4 in its canonical form only: a host name or
    // another spelling could name a quarantined printer under another key.
    for target in targets {
      switch target {
      case .tcp(let host, _, _), .datagram(let host, _, _):
        guard IPv4Octets(host)?.description == host else { throw OperationRefused.noPrinter }
      default: break
      }
    }
    nextID += 1
    let operation = PrinterOperation(
      id: nextID, owner: owner, command: command, destination: destination, probes: probes, key: key, detail: detail,
      destinationName: name, sensitive: sensitive, session: session, dispatcher: identity, accepted: accepted,
      basedOn: basedOn, endpoints: Set(targets.map(endpoint)), epoch: min(epoch ?? interruptions, interruptions))
    // Refused at once when the check would refuse it; `admit` checks again before it is sent.
    try checkQuarantine(operation)
    return operation
  }

  /// The interruption count now. A workflow captures it when the user accepts it, and its
  /// later stages are accepted with it (`epoch:`), so an interruption in between refuses them.
  public var interruptionCount: UInt64 { interruptions }

  /// Accept work for the bar's printer, resolved now. `route` turns the printer into the
  /// destination the tool opens (for example port 9100, or the admin port 4000). `covers` names
  /// destinations later stages of the same workflow will write to: an interrupted frame to one
  /// of them since this was accepted refuses it too.
  func acceptSelected(_ command: PrinterCommand, owner: GateOwner, detail: String?, sensitive: Bool = false,
                      basedOn: [SettingsGroup: UInt64] = [:], covers: [PrinterDestination] = [],
                      route: (PrinterAddress) -> PrinterDestination?) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    let key = currentKey
    guard let address = key.address, let slot = Self.slot(for: key.kind), let destination = route(address) else {
      throw OperationRefused.noPrinter
    }
    return try make(command, owner: owner, destination: destination, key: key, detail: detail, name: name(key),
                    sensitive: sensitive, accepted: [.kind: .kind(key.kind), slot: address], basedOn: basedOn,
                    covers: covers)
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
    return try make(.g80(command), owner: .g80, destination: feed, probes: probes, key: key, detail: nil, name: name(key),
                    accepted: accepted)
  }

  /// Accept work for a destination that does not follow the bar (a typed address, the
  /// monitor IP, a bootloader). `accepted` names what it still depends on.
  /// `since` is the window session the request started in (a click whose values were
  /// resolved asynchronously); a close since then refuses it. `epoch` is the interruption
  /// count then (``interruptionCount``): an interrupted frame since then refuses it for good.
  func acceptExplicit(_ command: PrinterCommand, owner: GateOwner, destination: PrinterDestination, name: String,
                      detail: String?, sensitive: Bool = false, accepted: [PrinterSlot: PrinterAddress] = [:],
                      since: UInt64? = nil, epoch: UInt64? = nil) throws -> PrinterOperation {
    guard !closing, since.map({ $0 == session }) ?? true else { throw OperationRefused.windowClosed }
    return try make(command, owner: owner, destination: destination, key: nil, detail: detail, name: name,
                    sensitive: sensitive, accepted: accepted, epoch: epoch)
  }

  /// Accept one console write on the connection open now.
  func acceptConsoleWrite(_ data: Data, endpoint: String?) throws -> PrinterOperation {
    guard !closing else { throw OperationRefused.windowClosed }
    guard case .console(let connection)? = resolve(.console) else { throw OperationRefused.noPrinter }
    return try make(.consoleWrite(data), owner: .console, destination: .console(connection: connection), key: nil,
                    detail: data.hexString, name: endpoint ?? "", accepted: [.console: .console(connection: connection)])
  }

  /// POS Printer Test's destination for a printer: port 9100 over the network.
  func posRoute(_ address: PrinterAddress) -> PrinterDestination? {
    switch address {
    case .usb(let printer): return printer.hasAttachIdentity ? .usb(printer) : nil
    case .network(let host):
      guard let ip = IPv4Octets(host) else { return nil }
      return .tcp(host: ip.description, port: LANTools.printPort, connectTimeout: posConnectTimeout())
    case .serial(let path, let configuration): return .serial(path: path, configuration: configuration)
    default: return nil
    }
  }

  /// G80 Utility's destination for a printer: port 9100 with a 2 s connect timeout, the serial
  /// port with G80's line settings (DTR and RTS on) if it is present.
  func g80Route(_ address: PrinterAddress) -> PrinterDestination? {
    switch address {
    case .usb(let printer): return printer.hasAttachIdentity ? .usb(printer) : nil
    case .network(let host):
      guard (try? G80.ipv4(host)) != nil, let ip = IPv4Octets(host) else { return nil }
      return .tcp(host: ip.description, port: 9100, connectTimeout: .seconds(2))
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
      // A valid address, in its canonical form; never a host name.
      guard let ip = IPv4Octets(host.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
      return .tcp(host: ip.description, port: 9100, connectTimeout: nil)
    case .serial(let path, let configuration):
      return .serial(path: path, configuration: SerialConfiguration(baud: configuration.baud, flow: configuration.flow,
                                                                    dtr: true, rts: true))
    default: return nil
    }
  }

  // MARK: The check

  /// The one check every write passes: after gate admission, immediately before its
  /// transport is opened or written. Refuses when the window closed since the operation was
  /// accepted, when any slot it depends on now resolves to something else, and when any
  /// physical endpoint it writes to is quarantined or was since it was accepted.
  func admit(_ operation: PrinterOperation) async throws {
    try Task.checkCancellation()
    guard operation.dispatcher == identity else { throw OperationRefused.destinationChanged }
    guard !closing, !terminated, operation.session == session else { throw OperationRefused.windowClosed }
    try checkQuarantine(operation)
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
    // Bytes built from a reading are refused once another write may have changed it. The
    // operation's own earlier admissions (its open, its probe) do not count.
    for (group, count) in operation.basedOn {
      let now = changes[group] ?? (0, 0)
      guard now.count == count || (now.by == operation.id && now.count == count + 1) else {
        throw HomeProblem.readAgain
      }
    }
    for group in Self.groups(changedBy: operation.command) where changes[group]?.by != operation.id {
      changes[group] = ((changes[group]?.count ?? 0) + 1, operation.id)
    }
  }

  /// How many admitted writes may have changed a group so far.
  public func changeCount(_ group: SettingsGroup) -> UInt64 { changes[group]?.count ?? 0 }

  /// The groups a command may change. Reads, cuts, tests, counters, logos and packets for
  /// another known setting change none; bytes the app cannot classify may change any.
  nonisolated static func groups(changedBy command: PrinterCommand) -> Set<SettingsGroup> {
    switch command {
    case .g80(let g80):
      switch g80 {
      case .readCounters, .readStatus, .liveStatus, .refreshStatistics, .readWireless, .identify, .readSelected,
        .readFields, .monitor, .verifyAddress, .cuts, .interfaceTest, .clearCounters, .clearAllCounters,
        .downloadLogos, .writeWireless, .writeSerial:
        return []
      case .send(let packets, _), .labeled(let packets, _), .write(_, let packets, _):
        return packets.reduce(into: Set<SettingsGroup>()) { $0.formUnion(groups(changedBy: $1)) }
      case .factoryDefault, .restart, .timedSend:
        return Set(SettingsGroup.allCases)
      }
    case .consoleConnect, .netMonitor: return []
    default: return Set(SettingsGroup.allCases)
    }
  }

  /// The groups one G80 packet may change.
  nonisolated static func groups(changedBy packet: Data) -> Set<SettingsGroup> {
    let p = Data([0x1F, 0x1B, 0x1F]), h = p + Data("SZJBZF".utf8)
    if packet.count == 11, packet.starts(with: p + Data([0xA1])) { return [.dip] }
    // Exactly one cut-beep packet (with or without the enable flag); anything longer may
    // carry other packets and counts as unclassified.
    let beep = h + Parameter.beep.key + Data([2])
    if packet.starts(with: beep), [beep.count + 2, beep.count + 3].contains(packet.count) { return [.cutBeep] }
    if packet == G80.cut || PrinterTest.allCases.contains(where: { $0.packet == packet }) { return [] }
    // IP, gateway and MAC setters (G067, G068, G069).
    if packet.count == 11, packet.starts(with: p + Data([0x91, 0, 0x49, 0x50])) { return [] }
    if packet.count == 16, packet.starts(with: h + Parameter.gateway.key + Data([2])) { return [] }
    if packet.count == 13, packet.starts(with: p + Data([0x91, 0, 0x49, 0x44])) { return [] }
    for field in Parameter.allCases where !field.options.isEmpty && field != .dip {
      if field.options.indices.contains(where: { (try? field.setting($0)) == packet }) { return [] }
    }
    return Set(SettingsGroup.allCases)
  }

  // MARK: Writers

  /// A transport for the operation's destination, or one of its probes. Every open and every
  /// write runs ``admit(_:)`` first, so a session that opens per transaction, writes several
  /// packets or probes before it acts is checked at each boundary, and the underlying port is
  /// created only once the check passed.
  func transport(for operation: PrinterOperation, at destination: PrinterDestination? = nil) throws -> AdmittedTransport {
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
    let admit: @Sendable () async throws -> Void = { [weak self] in
      guard let self else { throw OperationRefused.windowClosed }
      try await self.admit(operation)
    }
    // Every write is checked: against the operation, or for the console's connection, against
    // the permit ``writeConsole(_:on:)`` issues for exactly that transport and those bytes.
    let guardWrite: @Sendable (Data) async throws -> Void
    var token: UInt64?
    if case .consoleConnect = operation.command {
      nextConsoleTransport += 1
      let id = nextConsoleTransport
      token = id
      guardWrite = { [weak self] data in
        guard let self, await self.takeConsolePermit(data, transport: id) else { throw OperationRefused.destinationChanged }
      }
    } else {
      guardWrite = { _ in try await admit() }
    }
    let frame: @Sendable (Bool) async -> Void = { [weak self] began in await self?.noteFrame(began) }
    let interrupted: @Sendable () async -> Void = { [weak self] in await self?.frameInterrupted(target) }
    return TransportRecipe(endpoint: Self.endpoint(target), build: make, admit: admit, guardWrite: guardWrite, frame: frame,
                           interrupted: interrupted, token: token, rate: Self.rate(target))
  }

  /// A destination's speed in bytes a second, for write deadlines: a serial port's own rate,
  /// every other link assumed no faster than 9600 baud (as G80 sessions use it).
  nonisolated static func rate(_ destination: PrinterDestination) -> Int {
    if case .serial(_, let configuration) = destination { return Session.bytesPerSecond(serial: configuration) }
    return Session.slowestRate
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
    case .datagram(let host, let port, _):
      return TransportEndpoint(kind: .tcp, id: "\(host):\(port)", displayName: "\(host):\(port)")
    case .spooler(let queue):
      return TransportEndpoint(kind: .mock, id: queue, displayName: queue)
    }
  }

  /// Send a POS operation through the link's queue. The link runs ``admit(_:)`` when the
  /// request's turn comes, before it reuses or opens a port, and opens exactly the
  /// operation's destination.
  func sendPOS(_ operation: PrinterOperation) async throws -> Int {
    guard case .pos(let payload) = operation.command, let target = posTarget(operation.destination) else {
      throw OperationRefused.noPrinter
    }
    var redaction: (@Sendable (Int) -> String)?
    if operation.sensitive { redaction = { @Sendable count in PrinterDispatch.redactionNote(count) } }
    let destination = operation.destination
    let request = POSRequest(target: target, redaction: redaction, frame: { [weak self] began in
      await self?.noteFrame(began)
    }, interrupted: { [weak self] in
      await self?.frameInterrupted(destination)
    }) { [weak self] in
      guard let self else { throw OperationRefused.windowClosed }
      try await self.admit(operation)
    }
    do {
      return try await posLink.send(payload.steps, to: request)
    } catch let partial as POSPartialSend {
      throw PartialSend(sent: partial.sent, total: partial.total, reason: partial.reason)
    }
  }

  /// The traffic log's line for bytes kept out of it.
  nonisolated static func redactionNote(_ count: Int) -> String {
    String(format: L("%lld bytes not shown: they hold a password or key"), Int64(count))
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
  /// that only ``writeConsole(_:on:)`` issues, for this very transport.
  func connectConsole(_ operation: PrinterOperation, on connection: PrinterConnection) async throws {
    guard case .consoleConnect = operation.command else { throw OperationRefused.noPrinter }
    try await admit(operation)
    let transport = try transport(for: operation)
    await connection.connect(transport)
    if connection.transport as AnyObject === transport, let token = transport.token {
      consoleTransports = [connection.connectionID: token]
      consoleDestinations = [connection.connectionID: operation.destination]
    }
  }

  /// One console write, after ``admit(_:)``, on the connection it was accepted for. The permit
  /// names that connection's transport and the bytes, so no other transport or write can use it.
  func writeConsole(_ operation: PrinterOperation, on connection: PrinterConnection) async throws {
    guard case .consoleWrite(let data) = operation.command, case .console(let id) = operation.destination else {
      throw OperationRefused.noPrinter
    }
    try await admit(operation)
    guard let transport = consoleTransports[id] else { throw OperationRefused.destinationChanged }
    // Refused before its first byte when it could not finish in 30 minutes at the link's speed.
    let rate = consoleDestinations[id].map(Self.rate) ?? Session.slowestRate
    guard data.count <= Session.largestWrite(bytesPerSecond: rate) else { throw G80Error.tooLarge }
    consolePermit = (transport, data)
    defer { consolePermit = nil }
    if let failure = await connection.write(data, connection: id) { throw ConsoleWriteFailed(error: failure) }
  }

  private func takeConsolePermit(_ data: Data, transport: UInt64) -> Bool {
    guard let permit = consolePermit, permit.transport == transport, permit.data == data else { return false }
    consolePermit = nil
    return true
  }

  /// Auto Set IP's Save, after ``admit(_:)``: one datagram with the packet the operation holds,
  /// from the interface it was accepted with. Refused when that interface is gone.
  func sendDatagram(_ operation: PrinterOperation) async throws {
    guard case .autoIPSave(let packet) = operation.command,
          case .datagram(let host, let port, let interface) = operation.destination else {
      throw OperationRefused.noPrinter
    }
    try await admit(operation)
    if let interface, !interfaces().contains(interface) { throw OperationRefused.interfaceGone }
    log.append(.sent, packet, note: "UDP \(host):\(port)")
    try await AutoIP.save(packet, exchange: datagrams(interface), host: host, port: port)
  }

  /// Driver Print: the text goes to the queue the operation names, after ``admit(_:)``, only if
  /// that queue is still installed. Never another queue.
  func printDriver(_ operation: PrinterOperation) async throws -> String {
    guard case .driverPrint(let text, let title) = operation.command, case .spooler(let queue) = operation.destination,
          !queue.isEmpty else {
      throw OperationRefused.queueUnavailable
    }
    try await admit(operation)
    let installed = try await spooler.queues()
    try await admit(operation)
    guard installed.contains(queue) else { throw OperationRefused.queueUnavailable }
    return try await spooler.submit(text, queue, title)
  }

  /// Driver Print's “Printer…”: the system print dialog opens only after ``admit(_:)``,
  /// immediately before it runs, with the queue chosen at the click preselected (empty: the
  /// system's). The user may pick another queue there; the app cannot tell which device any
  /// queue drives, so it is refused while any endpoint is quarantined.
  func showPrintDialog(_ operation: PrinterOperation) async throws {
    guard case .printDialog(let text, let title) = operation.command, case .spooler(let queue) = operation.destination else {
      throw OperationRefused.queueUnavailable
    }
    try await admit(operation)
    spooler.dialog(text, queue, title)
  }

  /// Net Monitor's transports: a new one per reconnect, each running ``admit(_:)`` before
  /// it opens. The loop's own target is ignored: the operation's destination is used.
  func monitorFactory(_ operation: PrinterOperation) -> POSTransportFactory {
    guard case .netMonitor = operation.command, let recipe = try? recipe(for: operation) else {
      return { _ in RefusedTransport() }
    }
    return { _ in recipe.make() }
  }

  /// Connect test: opens and closes TCP connections, writes nothing. A valid address is
  /// used in its canonical form.
  func connectTest(host: String, timeout: Duration) async -> Bool {
    let host = IPv4Octets(host)?.description ?? host
    return await LANTools.connectTest(host: host, timeout: timeout, factory: posFactory)
  }

  // MARK: Frames

  /// A frame started (true) or ended (false).
  func noteFrame(_ began: Bool) {
    if began {
      framesRunning += 1
      return
    }
    framesRunning = max(0, framesRunning - 1)
    guard framesRunning == 0 else { return }
    let waiters = frameWaiters
    frameWaiters = []
    waiters.forEach { $0.resume() }
  }

  // MARK: Quarantine

  /// The physical endpoint an operation's destination writes to: the USB port (shared by a
  /// printer and a bootloader at the same location), the network host (every port), the
  /// serial path, the console's pinned printer. A datagram may reach any network printer and
  /// a print queue any printer: they stand for every network endpoint, and every endpoint. So
  /// does a bootloader whose location is unknown: it is never keyed by a zero location.
  func physical(_ destination: PrinterDestination) -> String {
    switch destination {
    case .usb(let printer): return Self.port(printer.locationID)
    case .hid(let device): return device.locationID.map(Self.port) ?? Self.anyEndpoint
    case .tcp(let host, _, _): return "net:" + host
    case .serial(let path, _): return "serial:" + path
    case .console(let connection): return consoleDestinations[connection].map(physical) ?? Self.anyEndpoint
    case .datagram: return Self.anyNetwork
    case .spooler: return Self.anyEndpoint
    }
  }

  private func endpoint(_ destination: PrinterDestination) -> PhysicalEndpoint {
    switch destination {
    case .usb(let printer): return PhysicalEndpoint(match: physical(destination), device: printer)
    case .console(let connection):
      if let pinned = consoleDestinations[connection] { return endpoint(pinned) }
      return PhysicalEndpoint(match: Self.anyEndpoint, device: nil)
    default: return PhysicalEndpoint(match: physical(destination), device: nil)
    }
  }

  private static func port(_ location: UInt32) -> String { "port:" + String(format: "%08X", location) }
  private static let anyEndpoint = "*"
  private static let anyNetwork = "net:*"

  /// Whether `quarantine` covers the physical endpoint `match`.
  private static func covers(_ quarantine: String, _ match: String) -> Bool {
    match == anyEndpoint || quarantine == anyEndpoint || quarantine == match
      || (match == anyNetwork && quarantine.hasPrefix("net:"))
  }

  /// Whether a quarantine (active or not) covers an endpoint. A USB quarantine covers its port
  /// unless the device there is proven to be another one, and the same printer, recognised by
  /// its serial number, at any port.
  private static func covers(_ entry: Quarantine, _ endpoint: PhysicalEndpoint) -> Bool {
    guard let old = entry.device, let device = endpoint.device else { return covers(entry.match, endpoint.match) }
    if device.locationID == old.locationID { return !provenDifferent(device, old) }
    return sameSerial(device, old)
  }

  /// THE RULE, for every write path: while any quarantine is active, nothing is sent anywhere
  /// (the app cannot tell whether a USB printer and a network address are one machine); a
  /// USB quarantine left out because another device holds its port still refuses its own
  /// printer; and an operation is refused for good once a frame to one of its endpoints was
  /// interrupted after it was accepted.
  private func checkQuarantine(_ operation: PrinterOperation) throws {
    for entry in records where operation.endpoints.contains(where: { Self.covers(entry, $0) }) {
      throw OperationRefused.restartNeeded
    }
    if let entry = quarantined.first { throw OperationRefused.anotherRestartNeeded(entry.name) }
    for endpoint in operation.endpoints {
      if interruptedAt.contains(where: { Self.covers($0.key, endpoint.match) && $0.value > operation.epoch }) {
        throw OperationRefused.startAgain
      }
    }
  }

  /// A frame to `destination` ended without every byte confirmed (any failure once its last
  /// check passed, a first write whose delivery is unknown, a serial drain that did not
  /// finish): quarantine its physical endpoint and invalidate everything accepted for it
  /// before. Runs before the next queued write. Stored at once, so it survives a relaunch.
  func frameInterrupted(_ destination: PrinterDestination) {
    if case .console(let connection) = destination {
      // Reported under the printer the console is pinned to.
      if let pinned = consoleDestinations[connection] { frameInterrupted(pinned) }
      return
    }
    let match = physical(destination)
    guard match != Self.anyNetwork else { return }
    interruptions += 1
    interruptedAt[match] = interruptions
    var device: USBPrinter?
    if case .usb(let printer) = destination { device = printer }
    // The same printer again: its quarantine is still there. Another device at a port whose
    // printer is quarantined gets its own.
    let known = records.contains { entry in
      guard entry.match == match else { return false }
      guard let old = entry.device, let device else { return true }
      return !Self.provenDifferent(old, device)
    }
    guard !known else { return }
    let endpoint = Self.endpoint(destination)
    var id = endpoint.id
    var name = endpoint.displayName
    switch destination {
    case .usb(let printer):
      if let product = printer.product { name = String(format: L("%@ · %@"), product, endpoint.displayName) }
      if records.contains(where: { $0.id == id }) { id += "#" + String(interruptions) }
    case .hid(let bootloader):
      if let location = bootloader.locationID {
        name = String(format: L("%@ · %@"), bootloader.product ?? "HID", "USB " + String(format: "%08X", location))
      } else {
        id = "HID"
        name = bootloader.product ?? "HID"
      }
    default: break
    }
    records.append(Quarantine(id: id, name: name, match: match, device: device))
    recordsChanged()
  }

  /// The user switched the endpoint with this ID off and on: it may be written again. Work
  /// accepted before its frame was interrupted stays refused. Other endpoints stay quarantined.
  func acknowledgeRestart(_ id: String) {
    guard records.contains(where: { $0.id == id }) else { return }
    records.removeAll { $0.id == id }
    recordsChanged()
  }

  /// The quarantine of the bar's printer, if any.
  func quarantine(for address: PrinterAddress?) -> Quarantine? {
    let target: PhysicalEndpoint
    switch address {
    case .usb(let printer)?: target = PhysicalEndpoint(match: Self.port(printer.locationID), device: printer)
    case .network(let host)?:
      let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
      target = PhysicalEndpoint(match: "net:" + (IPv4Octets(host)?.description ?? host), device: nil)
    case .serial(let path, _)?: target = PhysicalEndpoint(match: "serial:" + path, device: nil)
    default: return nil
    }
    return quarantined.first { $0.match != Self.anyEndpoint && Self.covers($0, target) }
  }

  /// USB discovery listed `printers`. A quarantine whose port now holds a device proven to be
  /// another one (another vendor ID, product ID or serial number, each only where both report
  /// it) is left out while its own printer is not seen anywhere: that device never received
  /// the broken frame and may be used. The quarantine is kept, and applies again as soon as its
  /// printer, or a device not proven to be another one, is back at that port, or its printer
  /// (known by its serial number) at any port. Re-attaching proves no restart.
  func devicesListed(_ printers: [USBPrinter]) {
    listed = printers
    publish()
  }

  /// Whether a quarantine may concern a device present now (or nothing is known yet).
  private func active(_ entry: Quarantine) -> Bool {
    guard let old = entry.device, let listed else { return true }
    let displaced = listed.contains { $0.locationID == old.locationID && Self.provenDifferent($0, old) }
    return !displaced || listed.contains { Self.sameSerial($0, old) }
  }

  /// Store the records, then publish the active ones.
  private func recordsChanged() {
    if let store {
      store.set(try? JSONEncoder().encode(records.map(StoredQuarantine.init)), forKey: Self.storeKey)
      store.synchronize()
    }
    publish()
  }

  private func publish() {
    let active = records.filter(active)
    guard active != quarantined else { return }
    quarantined = active
    restartChanged()
  }

  /// Proven another device: a vendor ID, product ID or serial number differs where both report
  /// it. A value a device does not report (0, or no serial number) proves nothing.
  private static func provenDifferent(_ a: USBPrinter, _ b: USBPrinter) -> Bool {
    if a.vendorID != 0, b.vendorID != 0, a.vendorID != b.vendorID { return true }
    if a.productID != 0, b.productID != 0, a.productID != b.productID { return true }
    guard let x = a.serialNumber, let y = b.serialNumber, !x.isEmpty, !y.isEmpty else { return false }
    return x != y
  }

  /// The same printer, known by its vendor, product and serial number, all reported by both.
  private static func sameSerial(_ a: USBPrinter, _ b: USBPrinter) -> Bool {
    guard a.vendorID != 0, a.productID != 0, let x = a.serialNumber, !x.isEmpty else { return false }
    return a.vendorID == b.vendorID && a.productID == b.productID && x == b.serialNumber
  }

  /// Wait until no frame is being written.
  public func framesEnded() async {
    while framesRunning > 0 {
      await withCheckedContinuation { frameWaiters.append($0) }
    }
  }

  // MARK: Window

  /// The window closes: everything accepted so far is refused from now on, wherever it waits.
  func beginClosing() {
    closing = true
    session += 1
  }

  /// The window opened again. Never after ``terminate()``.
  func reopen() {
    guard !terminated else { return }
    closing = false
  }

  /// The app quits: closed for good. Nothing is accepted or admitted from now on, whatever
  /// reopens later.
  func terminate() {
    terminated = true
    closing = true
  }

  /// Close the POS link's held port, after the sends queued before.
  func closePOSPort() async { await posLink.close() }

  /// Calls running or waiting in the POS link's queue.
  var posQueuedCalls: Int { get async { await posLink.queuedCalls } }
}

/// A console write that failed on its connection, which already logged it.
struct ConsoleWriteFailed: Error {
  let error: any Error
}

/// How to make an operation's transport, away from the main actor.
private struct TransportRecipe: Sendable {
  let endpoint: TransportEndpoint
  let build: @Sendable () -> any PrinterTransport
  let admit: @Sendable () async throws -> Void
  let guardWrite: @Sendable (Data) async throws -> Void
  let frame: @Sendable (Bool) async -> Void
  let interrupted: @Sendable () async -> Void
  let token: UInt64?
  let rate: Int

  func make() -> AdmittedTransport {
    AdmittedTransport(endpoint: endpoint, make: build, admit: admit, guardWrite: guardWrite, frame: frame,
                      interrupted: interrupted, token: token, rate: rate)
  }
}

/// A transport made for one operation. Every open runs the operation's check first, and every
/// write or exchange the write check (the operation's check, or the console's permit), so
/// nothing is opened or written for a stale operation, even between the packets of one action.
/// A write marked ``WriteOptions/frame``, or whose bytes hold an NV definition or erasure
/// (``NVDefinition``), is checked the same way, then runs in a task of its own: the caller's
/// cancellation cannot cut it once its first byte may have left, and ``close()`` waits for it.
actor AdmittedTransport: PrinterTransport {
  nonisolated let endpoint: TransportEndpoint
  /// Identifies a console transport for the console's permits.
  nonisolated let token: UInt64?
  private let make: @Sendable () -> any PrinterTransport
  private var inner: (any PrinterTransport)?
  private let admit: @Sendable () async throws -> Void
  private let guardWrite: @Sendable (Data) async throws -> Void
  private let frame: @Sendable (Bool) async -> Void
  private let interrupted: @Sendable () async -> Void
  /// The frame being written, which a close waits for.
  private var frameWrite: Task<Result<Void, any Error>, Never>?
  private var opened = false
  private var log: TrafficLog?
  private var logChanged = false
  /// Writes that reached the port (not counting exchanges, which probe or query).
  private(set) var completedWrites = 0
  /// The link's speed in bytes a second, for write deadlines.
  private let rate: Int

  /// `make` runs only once the first open passed `admit`: nothing is created for a refused
  /// operation.
  init(endpoint: TransportEndpoint, make: @escaping @Sendable () -> any PrinterTransport,
       admit: @escaping @Sendable () async throws -> Void, guardWrite: @escaping @Sendable (Data) async throws -> Void,
       frame: @escaping @Sendable (Bool) async -> Void = { _ in }, interrupted: @escaping @Sendable () async -> Void = {},
       token: UInt64? = nil, rate: Int = Session.slowestRate) {
    self.endpoint = endpoint
    self.rate = rate
    self.make = make
    self.admit = admit
    self.guardWrite = guardWrite
    self.frame = frame
    self.interrupted = interrupted
    self.token = token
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
    // A frame being written (a console write, for example) is finished before the port closes.
    if let frameWrite { _ = await frameWrite.value }
    await inner?.close()
    opened = false
  }

  func write(_ data: Data, options: WriteOptions) async throws {
    // Every write gets at least 10 s plus its bytes at the link's speed (a console write, say,
    // asks only for the 10 s default), and one that could not finish in 30 minutes is refused
    // before anything is checked or written.
    guard data.count <= Session.largestWrite(bytesPerSecond: rate) else { throw G80Error.tooLarge }
    var options = options
    options.timeout = max(options.timeout, Session.writeDeadline(bytes: data.count, bytesPerSecond: rate))
    try await guardWrite(data)
    if options.frame || NVDefinition.found(in: data) {
      options.frame = true
      // The last check passed: from here the printer must get the whole frame.
      try Task.checkCancellation()
      await frame(true)
      let task = Task { () -> Result<Void, any Error> in
        do { return .success(try await self.innerWrite(data, options: options)) } catch { return .failure(error) }
      }
      frameWrite = task
      var result = await task.value
      if frameWrite == task { frameWrite = nil }
      if case .failure(let error) = result {
        // Past the last check, any failure leaves the printer in an unknown state: the first
        // write may have handed bytes over before it failed.
        if !(error is FrameInterrupted) { result = .failure(FrameInterrupted(unknownOf: data.count, reason: error)) }
        await interrupted()
      }
      await frame(false)
      try result.get()
    } else {
      try await innerWrite(data, options: options)
    }
    completedWrites += 1
  }

  private func innerWrite(_ data: Data, options: WriteOptions) async throws {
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
    try await guardWrite(request)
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
