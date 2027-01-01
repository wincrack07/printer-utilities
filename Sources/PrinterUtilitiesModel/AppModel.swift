import Combine
import Foundation
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore

/// Where the app's models get their devices. Tests substitute mocks and loopback.
public struct AppEnvironment {
  /// Transports for POS Printer Test's link.
  public var posTransports: POSTransportFactory = POSLink.systemFactory
  /// Transports for G80 Utility and the hex console.
  public var deviceTransports: DeviceTransportFactory = DeviceTarget.systemFactory
  /// USB snapshots for auto-detection: the initial list, then one per attach or removal.
  public var usbSnapshots: @Sendable () -> AsyncStream<[USBPrinter]> = { USBPrinterTransport.devices() }
  /// One USB snapshot, for Refresh.
  public var usbDiscover: @Sendable () async throws -> [USBPrinter] = { try await USBPrinterTransport.discover() }
  /// One ICMP echo, for Ping.
  public var pinger: LANTools.Pinger = LANTools.icmpPinger
  /// UDP for Find, Auto Set IP's search and Save, bound to a local interface.
  public var datagrams: @Sendable (IPv4Interface?) -> DatagramExchange = { AutoIP.udpExchange(interface: $0) }
  /// The local IPv4 interfaces present now (reads only).
  public var interfaces: @Sendable () -> [IPv4Interface] = { LANTools.localAddresses() }
  /// macOS's print queues, for Driver Print.
  public var spooler: DriverSpooler = .system
  /// Where Home remembers each printer's command set.
  public var defaults: UserDefaults = .standard

  /// The system's transports and discovery.
  public init() {}
}

/// The whole app's state: one connection, one gate, one traffic log, USB auto-detection
/// and the two tools' models.
///
/// Sources of truth for the shared bar: ``USBAutoDetect`` owns the connection type and the
/// USB choice; POS Printer Test's `Printer.ini` owns the serial port, baud, flow control and
/// printer IP. Every change is copied to the PrinterConnection used by G80 and the console,
/// and the printer IP also to G80's own preference.
///
/// The destination never changes under running or queued work: while anything runs or
/// waits, ``targetLocked`` is true and every bar edit and settings import is refused.
@MainActor public final class AppModel: ObservableObject {
  public let log = TrafficLog()
  public let gate = PortGate()
  /// Accepts every write to a printer and checks it before its transport opens.
  public let dispatch: PrinterDispatch
  public let connection: PrinterConnection
  public let detect: USBAutoDetect
  public let g80: Model
  public let pos: POSAppModel
  /// Shared bar status: the last detection event, or why work stopped.
  @Published public var status = ""
  @Published public private(set) var consoleLease: GateLease?
  /// The USB printer the console resolved and pinned when it connected.
  @Published public private(set) var consoleDevice: USBPrinter?
  /// The printer the console connected to, as confirmations name it. A connected console
  /// stays on it whatever the bar selects later.
  @Published public private(set) var consolePrinter: String?
  /// The bar's printer when the console connected.
  private var consoleKey: DestinationKey?
  /// USB discovery. The transport factories go to ``dispatch`` only.
  private let usbSnapshots: @Sendable () -> AsyncStream<[USBPrinter]>
  private let usbDiscover: @Sendable () async throws -> [USBPrinter]
  /// G80 Utility's selected tab.
  @Published public private(set) var tab: Int
  /// Whether the window shows Home rather than one of the two tools (Advanced).
  @Published public private(set) var showsHome: Bool
  /// Home's model.
  public private(set) lazy var home = HomeModel(app: self, defaults: homeDefaults, datagrams: homeDatagrams)
  private let homeDefaults: UserDefaults
  private let homeDatagrams: @Sendable (IPv4Interface?) -> DatagramExchange
  private var consoleGeneration = 0
  /// The bar's printer the last time it was checked.
  private var lastKey: DestinationKey?
  private var monitorTask: Task<Void, Never>?
  /// The window's open and close steps, run one after another.
  private var lifecycle: Task<Void, Never>?
  private var bag = Set<AnyCancellable>()
  /// While positive, the bar's own changes are not written back into the POS settings:
  /// the settings are the source being applied.
  private var applyingSettings = 0

  /// - Parameters:
  ///   - settingsURL: the Printer.ini to read and write.
  ///   - tool: a tool chosen at launch; it counts as a manual choice and opens it instead
  ///     of Home.
  ///   - launchSheet: a POS sheet opened at launch (screenshots).
  ///   - environment: transports and discovery.
  public init(settingsURL: URL = POSSettings.defaultURL, tool: Tool? = nil, launchSheet: POSSheet? = nil,
              tab: Int = 0, environment: AppEnvironment = AppEnvironment()) {
    usbSnapshots = environment.usbSnapshots
    usbDiscover = environment.usbDiscover
    homeDefaults = environment.defaults
    homeDatagrams = environment.datagrams
    self.tab = tab
    connection = PrinterConnection(log: log)
    // Quarantines not acknowledged before the last quit are restored here, before any work.
    dispatch = PrinterDispatch(gate: gate, log: log, posFactory: environment.posTransports,
                               deviceFactory: environment.deviceTransports, store: environment.defaults)
    dispatch.datagrams = environment.datagrams
    let interfaces = environment.interfaces
    dispatch.interfaces = { interfaces() }
    dispatch.spooler = environment.spooler
    pos = POSAppModel(log: log, dispatch: dispatch, settingsURL: settingsURL, launchSheet: launchSheet,
                      pinger: environment.pinger)
    g80 = Model(connection: connection, dispatch: dispatch)
    let settings = pos.settings
    let tool = tool ?? (launchSheet != nil ? .pos : nil)
    showsHome = tool == nil
    detect = USBAutoDetect(tool: tool ?? .g80, kind: settings.port.transportKind)
    if let tool { detect.chooseTool(tool) }
    copy(settings, launching: true)
    detect.isOperationRunning = { [weak self] in self?.operationRunning ?? false }
    connection.resolveUSB = { [weak self] in self?.resolveUSB() }
    pos.isTargetLocked = { [weak self] in self?.targetLocked ?? false }
    dispatch.resolve = { [weak self] slot in self?.resolve(slot) }
    dispatch.name = { [weak self] key in self?.name(for: key) ?? "" }
    quarantined = dispatch.quarantined
    restartNeeded = dispatch.restartNeeded
    dispatch.restartChanged = { [weak self] in
      guard let self else { return }
      let before = restartNeeded
      let new = dispatch.restartNeeded.contains { !before.contains($0) }
      quarantined = dispatch.quarantined
      restartNeeded = dispatch.restartNeeded
      if new { stopBackgroundSenders() }
    }
    dispatch.posConnectTimeout = { [weak self] in .seconds(self?.pos.settings.connectTimeout ?? 1) }
    dispatch.serialPresent = { [weak self] path in self?.connection.serialDevices.contains { $0.path == path } ?? false }
    // Every change of the list, selection or type clears what belongs to another printer at once.
    detect.didChange = { [weak self] in self?.destinationChanged() }
    // Console opens and writes need the console's live lease.
    connection.authorize = { [weak self] in self.flatMap { app in app.consoleLease.map(app.gate.holds) } ?? false }

    // Forward nested changes so views observing the app redraw.
    for publisher in [detect.objectWillChange, g80.objectWillChange, pos.objectWillChange, gate.objectWillChange,
                      connection.objectWillChange, home.objectWillChange] {
      publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }
    detect.$kind.removeDuplicates().sink { [weak self] kind in
      guard let self else { return }
      connection.kind = kind
      guard applyingSettings == 0 else { return }
      if let port = POSPort(kind), pos.settings.port != port { pos.settings.port = port }
    }.store(in: &bag)
    detect.$selectedID.removeDuplicates().sink { [weak self] id in
      guard let self else { return }
      connection.usbID = id == USBAutoDetect.anyPrinter ? nil : id
      // Printer.ini keeps the last real choice; clearing the selection does not rewrite it.
      if let id, applyingSettings == 0 {
        let stored = id == USBAutoDetect.anyPrinter ? "" : id
        if pos.settings.usbLocation != stored { pos.settings.usbLocation = stored }
      }
    }.store(in: &bag)
    detect.$printers.sink { [weak self] list in
      guard let self else { return }
      connection.setPrinters(list)
      stopWorkOnRemovedPrinters(list)
    }.store(in: &bag)
    detect.$event.compactMap { $0 }.sink { [weak self] in self?.status = GateText.event($0) }.store(in: &bag)
    // Copy the stored settings once they are committed. `$settings` publishes before the
    // value is stored, so a write-back from the bar would copy the old settings over the new.
    pos.settingsCommitted = { [weak self] settings in self?.apply(settings) }
    connection.$state.sink { [weak self] state in
      // The console's link closed by itself (unplugged, peer closed): let the tools in again.
      guard let self, state == .idle, connection.transport == nil, let lease = consoleLease else { return }
      gate.end(lease)
      consoleLease = nil
      consoleDevice = nil
      consolePrinter = nil
      consoleKey = nil
    }.store(in: &bag)
  }

  // MARK: Destination identity

  /// What each slot resolves to now. USB names the resolved attach, so another printer, or
  /// the same one plugged in again, is a different value; listing it again is not.
  private func resolve(_ slot: PrinterSlot) -> PrinterAddress? {
    switch slot {
    case .kind: return .kind(detect.kind)
    case .usb: return resolveUSB().map(PrinterAddress.usb)
    case .network:
      let host = pos.settings.printerIP
      return host.isEmpty ? nil : .network(host: host)
    case .serial:
      let settings = pos.settings
      return settings.serialPath.isEmpty ? nil
        : .serial(path: settings.serialPath, configuration: settings.serialConfiguration)
    case .console: return connection.state == .connected ? .console(connection: connection.connectionID) : nil
    case .bootloader: return nil
    }
  }

  /// The printer may have changed: clear, synchronously, every value read from another
  /// printer, and close the port POS keeps open for the previous one.
  private func destinationChanged() {
    // A different device at a quarantined USB port releases it.
    dispatch.devicesListed(detect.printers)
    g80.destinationMayHaveChanged()
    home.destinationMayHaveChanged()
    let key = dispatch.currentKey
    guard key != lastKey else { return }
    let first = lastKey == nil
    lastKey = key
    if !first { Task { await dispatch.closePOSPort() } }
  }

  /// The printer the shared bar points at, for confirmations: name and connection. A USB
  /// printer is named with its serial number, or its location when it has none, so two
  /// printers of the same model can be told apart.
  public var destinationName: String { name(for: dispatch.currentKey) }

  /// The name of the printer `key` resolves to.
  private func name(for key: DestinationKey) -> String {
    let name: String
    let kind: String
    switch (key.kind, key.address) {
    case (.usb, let address):
      if case .usb(let printer)? = address {
        let serial = printer.serialNumber.flatMap { $0.isEmpty ? nil : $0 }
        name = String(format: L("%@ · %@"), printer.product ?? String(format: "%04X:%04X", printer.vendorID, printer.productID),
                      serial ?? printer.id)
      } else {
        name = L("No USB printer")
      }
      kind = "USB"
    case (.tcp, let address):
      if case .network(let host)? = address { name = host } else { name = "" }
      kind = "Ethernet"
    case (.serial, let address):
      if case .serial(let path, _)? = address { name = URL(fileURLWithPath: path).lastPathComponent } else { name = "" }
      kind = "RS232"
    default:
      name = key.kind.rawValue
      kind = ""
    }
    return kind.isEmpty ? name : String(format: L("%@ · %@"), name, kind)
  }

  /// The POS settings changed: they are the source. The bar follows in one direction only,
  /// then the committed settings are copied once.
  private func apply(_ settings: POSSettings) {
    applyingSettings += 1
    defer { applyingSettings -= 1 }
    // An imported Printer.ini or Port Settings may name another port.
    if detect.kind != settings.port.transportKind { detect.kind = settings.port.transportKind }
    copy(pos.settings)
    destinationChanged()
  }

  /// Copy the POS settings that the shared bar shows into the connection. A later edit of
  /// the printer IP is also saved as G80's IP; launching writes nothing.
  private func copy(_ settings: POSSettings, launching: Bool = false) {
    if connection.serialPath != settings.serialPath { connection.serialPath = settings.serialPath }
    let serial = SerialConfiguration(
      baud: settings.baudRate, flow: settings.flowControl.serialFlow, dtr: true, rts: true)
    if connection.serialConfiguration != serial { connection.serialConfiguration = serial }
    if connection.host != settings.printerIP {
      connection.host = settings.printerIP
      if !launching { Preferences.save(settings.printerIP) }
    }
  }

  // MARK: Window lifecycle

  /// The window appeared. Discovery starts after any close still in progress, so a quick
  /// close and reopen never ends with discovery stopped. Once the app quits nothing reopens.
  public func windowOpened() {
    guard quitting == nil else { return }
    enqueueLifecycle {
      // The quit may have begun while this step waited in the queue.
      guard $0.quitting == nil, !$0.dispatch.terminated else { return }
      $0.gate.reopen()
      $0.dispatch.reopen()
      $0.startMonitoring()
    }
  }

  /// The window disappeared. Pending requests are invalidated and new ones refused at
  /// once; then its work and discovery stop (``shutdown()``), after any earlier step.
  public func windowClosed() {
    beginClosing()
    enqueueLifecycle { await $0.shutdown() }
  }

  /// Synchronously: refuse new requests to the printer, drop every request waiting for the
  /// gate, refuse every operation already accepted, by any tool and wherever it waits
  /// (including POS admin commands in the link's queue), and signal every long-lived
  /// operation to stop (AutoSend, G80's timers and action, Net Monitor, Ping) before any of
  /// them is awaited, so none of them sends during teardown.
  private func beginClosing() {
    gate.close()
    dispatch.beginClosing()
    pos.cancelAutoSend()
    g80.stopTimers()
    g80.cancel()
    pos.netMonitor.stop()
    pos.ping.stop()
  }

  /// A printer was quarantined. The app cannot tell whether a USB printer and a network address
  /// are one machine, so the senders that run by themselves stop now: G80's monitor and timed
  /// send, and Net Monitor. AutoSend, accepted before the interruption, is refused at its next
  /// tick and says so. None starts again while a quarantine is active. Ping writes to no printer.
  private func stopBackgroundSenders() {
    g80.stopTimers()
    pos.netMonitor.stop()
  }

  /// Wait until every window open and close step requested so far has run.
  public func windowLifecycleSettled() async {
    while let step = lifecycle {
      await step.value
      if lifecycle == step { lifecycle = nil }
    }
  }

  private func enqueueLifecycle(_ step: @escaping @MainActor (AppModel) async -> Void) {
    let previous = lifecycle
    lifecycle = Task { [weak self] in
      await previous?.value
      guard let self else { return }
      await step(self)
    }
  }

  // MARK: Discovery

  /// Start watching USB printers and listing serial ports, for the lifetime of the window.
  /// ``shutdown()`` stops it after the work that depends on it.
  public func startMonitoring() {
    guard monitorTask == nil else { return }
    monitorTask = Task { await monitor() }
  }

  /// Whether discovery runs.
  public var monitoring: Bool { monitorTask != nil }

  /// Watch USB printers and list serial ports until cancelled. Reads only.
  public func monitor() async {
    await connection.refreshSerialPorts()
    pos.refreshLocalIP()
    await detect.run(usbSnapshots())
  }

  /// Rescan serial ports, local addresses and USB printers.
  public func refresh() async {
    await connection.refreshSerialPorts()
    pos.refreshLocalIP()
    if let list = try? await usbDiscover() { detect.apply(list) }
  }

  /// The shared USB choice as one present printer. ``USBAutoDetect/anyPrinter`` (the
  /// original's “Random USB”) resolves to the first printer in the list; work that starts
  /// with it pins that printer until it ends.
  /// A printer whose attach cannot be identified (no session ID, no registry entry ID)
  /// resolves to nothing: another device on its port could not be told apart, so it is
  /// never reused automatically.
  public func resolveUSB() -> USBPrinter? {
    guard let id = detect.selectedID else { return nil }
    let printer = id == USBAutoDetect.anyPrinter ? detect.printers.first : detect.printers.first { $0.id == id }
    return printer.flatMap { $0.hasAttachIdentity ? $0 : nil }
  }

  // MARK: Locking the destination

  /// Anything running that a selection change or tool switch would disturb.
  public var operationRunning: Bool {
    gate.isBusy || g80.busy || g80.timing || pos.busy || pos.autoSending || consoleLease != nil
      || connection.transport != nil
  }

  /// True while any work runs or waits on the current destination, including queued POS
  /// sends and AutoSend. The bar, imports and every other change of the destination are refused.
  public var targetLocked: Bool {
    g80.blocked || pos.busy || pos.autoSending || consoleLease != nil || gate.isBusy
  }

  /// Settings in the bar stay fixed while a tool works on the current target.
  public var barLocked: Bool { targetLocked }

  private func refuseTargetChange() -> Bool {
    guard targetLocked else { return false }
    status = L("Wait for the running operation to finish before changing the printer.")
    return true
  }

  /// Change the connection type, unless work runs on the current destination.
  @discardableResult
  public func setKind(_ kind: TransportKind) -> Bool {
    if refuseTargetChange() { return false }
    detect.kind = kind
    destinationChanged()
    return true
  }

  /// Pick a USB printer, ``USBAutoDetect/anyPrinter`` or nothing, unless work runs on the
  /// current destination.
  @discardableResult
  public func selectUSB(_ id: String?) -> Bool {
    if refuseTargetChange() { return false }
    detect.select(id)
    destinationChanged()
    return true
  }

  /// Edit the POS settings the bar shows (serial port, baud, flow control, printer IP) or
  /// the Port Settings, unless work runs on the current destination.
  @discardableResult
  public func updateSettings(_ change: (inout POSSettings) -> Void) -> Bool {
    if refuseTargetChange() { return false }
    var settings = pos.settings
    change(&settings)
    pos.settings = settings
    destinationChanged()
    return true
  }

  /// Whether a settings import may start now. Sets the refusal message when not.
  public func mayImportSettings() -> Bool {
    guard targetLocked else { return true }
    pos.status = L("Wait for the running operation to finish before importing settings.")
    return false
  }

  /// Import a Printer.ini. Refused while work runs or waits. The USB printer follows the
  /// live selection: the file's USB location is applied through ``USBAutoDetect/select(_:)``
  /// only when that printer is connected; otherwise the current choice stays and the status
  /// says so. The picker and the POS destination never disagree.
  @discardableResult
  public func importSettings(_ data: Data) -> Bool {
    guard mayImportSettings() else { return false }
    applyingSettings += 1
    defer { applyingSettings -= 1 }
    var imported = POSSettings(data: data)
    var note = L("Settings imported")
    if let location = imported.usbLocationID {
      let interface = imported.usbInterface
      let match = detect.printers.first {
        $0.locationID == location && (interface == nil || $0.interfaceNumber == interface)
      }
      if let match {
        if match.id != detect.selectedID { detect.select(match.id) }
      } else {
        note = String(format: L("Settings imported. USB printer %@ is not connected; the current choice stays."),
                      imported.usbLocation)
      }
    }
    switch detect.selectedID {
    case nil: imported.usbLocation = pos.settings.usbLocation
    case USBAutoDetect.anyPrinter: imported.usbLocation = ""
    case let id?: imported.usbLocation = id
    }
    pos.settings = imported
    pos.status = note
    destinationChanged()
    return true
  }

  // MARK: Tools

  /// The user picked a tool. Refused while firmware is flashing, so its progress stays visible.
  /// G80's administrator timeout is checked before its controls come back.
  @discardableResult
  public func choose(_ tool: Tool) -> Bool {
    guard !g80.flashing || tool == .g80 else { return false }
    if tool == .g80 { g80.expireAdmin() }
    detect.chooseTool(tool)
    showsHome = false
    return true
  }

  /// Show Home. Refused while firmware is flashing, which pins G80 Utility. The tool a
  /// printer suggests is kept for Advanced; Home does not count as a tool choice.
  @discardableResult
  public func showHome() -> Bool {
    guard !g80.flashing else { return false }
    showsHome = true
    return true
  }

  /// Select one of G80's tabs. Refused while firmware is flashing, which pins the Firmware tab.
  @discardableResult
  public func selectTab(_ index: Int) -> Bool {
    guard !g80.flashing || index == tab else { return false }
    tab = index
    return true
  }

  /// Show G80 Utility on one of its tabs (G80 Utility menu).
  @discardableResult
  public func showG80Tab(_ index: Int) -> Bool {
    guard !g80.flashing || (index == tab && detect.tool == .g80 && !showsHome) else { return false }
    guard choose(.g80) else { return false }
    return selectTab(index)
  }

  /// The main window became active or inactive.
  public func windowActivityChanged(active: Bool) {
    g80.windowActivityChanged(active: active)
  }

  /// Stop work pinned to a USB printer that left the list: G80's timers, AutoSend and the
  /// console. The same attach must still be present; a printer on another port, or another
  /// attach on the same port, is never used instead.
  private func stopWorkOnRemovedPrinters(_ list: [USBPrinter]) {
    func gone(_ printer: USBPrinter?) -> USBPrinter? {
      guard let printer, !list.contains(where: {
        $0.id == printer.id && $0.sessionID == printer.sessionID && $0.registryEntryID == printer.registryEntryID
          && printer.hasAttachIdentity
      }) else {
        return nil
      }
      return printer
    }
    var removed: USBPrinter?
    if let printer = gone(g80.timerDevice) {
      g80.stopTimers()
      removed = printer
    }
    if let printer = gone(pos.autoSendDevice) {
      let message = GateText.event(.removed(printer))
      Task { await pos.stopAutoSend(reason: message) }
      removed = printer
    }
    if let printer = gone(consoleDevice) {
      Task { await disconnectConsole() }
      removed = printer
    }
    if let removed {
      let message = GateText.event(.removed(removed))
      status = message
      log.append(.info, Data(), note: message)
    }
  }

  // MARK: Console

  /// Open the hex console's own connection to the bar's printer as it is now. It holds the
  /// gate from before the open starts until after the transport is closed.
  public func connectConsole() async {
    guard consoleLease == nil, connection.state == .idle else { return }
    let operation: PrinterOperation
    do {
      operation = try dispatch.acceptSelected(.consoleConnect, owner: .console, detail: nil, route: dispatch.consoleRoute)
    } catch {
      status = POSAppModel.message(for: error)
      return
    }
    let generation = consoleGeneration
    do {
      let lease = try await gate.begin(GateActivity(.console, L("Hex console")))
      // A disconnect or window close while this waited for the gate cancels it.
      guard generation == consoleGeneration, consoleLease == nil else {
        gate.end(lease)
        return
      }
      consoleLease = lease
      if case .usb(let printer) = operation.destination { consoleDevice = printer } else { consoleDevice = nil }
      consolePrinter = operation.destinationName
      consoleKey = operation.key
      do { try await dispatch.connectConsole(operation, on: connection) } catch {
        status = POSAppModel.message(for: error)
      }
      if consoleLease == lease, connection.transport == nil, connection.state == .idle {
        gate.end(lease)
        consoleLease = nil
        consoleDevice = nil
        consolePrinter = nil
        consoleKey = nil
      }
    } catch let error as GateBusyError {
      status = GateText.refusal(error)
    } catch {
      status = error.localizedDescription
    }
  }

  /// Whether the console is connected to another printer than the one the bar selects now.
  /// It keeps writing to the printer it connected to; the bar shows which.
  public var consoleElsewhere: Bool {
    consolePrinter != nil && consoleKey != nil && consoleKey != dispatch.currentKey
  }

  /// Fix a console send when its confirmation opens: the bytes and the connection open now.
  /// The confirmation names the printer the console connected to.
  public func prepareConsoleSend(_ data: Data) -> PrinterOperation? {
    do { return try dispatch.acceptConsoleWrite(data, endpoint: consolePrinter ?? connection.transport?.endpoint.displayName) } catch {
      status = POSAppModel.message(for: error)
      return nil
    }
  }

  /// Send a console write fixed earlier, only on the connection it was fixed for.
  public func runConsole(_ operation: PrinterOperation) async {
    do { try await dispatch.writeConsole(operation, on: connection) } catch {
      let failure = (error as? ConsoleWriteFailed)?.error ?? error
      let message = (failure as? G80Error).map { L($0.rawValue) } ?? POSAppModel.message(for: failure)
      status = message
      // A failure on the connection was logged there already.
      if !(error is ConsoleWriteFailed) { log.append(.error, Data(), note: message) }
    }
  }

  /// Close the console's connection, waiting for an open still in flight, then release its
  /// lease. Safe to call at any time and more than once.
  public func disconnectConsole() async {
    consoleGeneration += 1
    await connection.disconnect()
    if let lease = consoleLease { gate.end(lease) }
    consoleLease = nil
    consoleDevice = nil
    consolePrinter = nil
    consoleKey = nil
  }

  /// The console button: connect when idle, otherwise disconnect.
  public func toggleConsole() async {
    if consoleLease != nil || connection.state != .idle {
      await disconnectConsole()
    } else {
      await connectConsole()
    }
  }

  /// The app quits: new work is refused at once, then the window's whole shutdown runs (every
  /// frame written to the end, every port closed, so a serial port's close drains its queued
  /// output), and only then does this return. Quitting is final: from the first call nothing
  /// reopens (``windowOpened()`` does nothing), and a second call waits for the first.
  public func prepareToQuit() async {
    if let quitting { return await quitting.value }
    // Latched first: a window-open step already queued finds it and does nothing.
    dispatch.terminate()
    windowClosed()
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await windowLifecycleSettled()
    }
    quitting = task
    await task.value
  }

  /// Set by the first ``prepareToQuit()`` and never cleared.
  private var quitting: Task<Void, Never>?

  /// Physical endpoints whose last frame ended without every byte confirmed
  /// (``PrinterDispatch/quarantined``): nothing more is sent to them until the restart of
  /// each is acknowledged.
  @Published public private(set) var quarantined: [Quarantine] = []

  /// The IDs of ``quarantined``.
  @Published public private(set) var restartNeeded: [String] = []

  /// The user switched the endpoint with this ID off and on. Only that endpoint is released;
  /// work accepted before its frame was interrupted stays refused.
  public func acknowledgeRestart(_ id: String) { dispatch.acknowledgeRestart(id) }

  /// The user switched the printer the bar selects off and on.
  public func acknowledgeRestart() {
    if let entry = dispatch.quarantine(for: dispatch.currentKey.address) { dispatch.acknowledgeRestart(entry.id) }
  }

  /// Window closing: refuse and drop pending requests, stop AutoSend, G80's timers and
  /// action, Net Monitor and the console, wait for each and for admitted work, close the POS
  /// link's idle port, then stop USB discovery, which unplug detection needed until then.
  public func shutdown() async {
    beginClosing()
    await pos.stopAutoSend()
    await g80.stopAll()
    g80.close()
    await pos.netMonitor.stopAndWait()
    pos.ping.stop()
    await disconnectConsole()
    // Work admitted before the close finishes (or is refused as stale) before the port closes.
    await gate.drained()
    // An NV definition that started is written to the end.
    await dispatch.framesEnded()
    await dispatch.closePOSPort()
    let monitor = monitorTask
    monitorTask = nil
    monitor?.cancel()
    await monitor?.value
  }
}

extension POSPort {
  public var transportKind: TransportKind {
    switch self {
    case .com: return .serial
    case .usb: return .usb
    case .net: return .tcp
    }
  }

  public init?(_ kind: TransportKind) {
    switch kind {
    case .serial: self = .com
    case .usb: self = .usb
    case .tcp: self = .net
    default: return nil
    }
  }
}
