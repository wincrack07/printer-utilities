import Foundation
import PrinterKit
import PrinterKitUI
import POSTestCore
import UtilitiesCore

/// Sub-dialogs shown as sheets.
public enum POSSheet: Identifiable, Hashable {
    case portSettings, blackMark80, blackMark76, netSettings, nvLogo, nvLogo2, multiLogo, raster, qr
    case dip(DIPModel), bluetooth, autoIP, ping, driverTest, paperSaving, queuing

    public var id: String {
        switch self {
        case .dip(let model): return "dip-" + model.rawValue
        default: return String(describing: self)
        }
    }

    /// Names accepted by the `-POSOpenSheet` launch argument (used for screenshots).
    public static let byName: [String: POSSheet] = [
        "port": .portSettings, "bm80": .blackMark80, "bm76": .blackMark76, "net": .netSettings, "nv1": .nvLogo,
        "nv2": .nvLogo2, "multi": .multiLogo, "raster": .raster, "qr": .qr, "dip76": .dip(.p76e), "dip58": .dip(.p58),
        "dip80": .dip(.p80), "bt": .bluetooth, "autoip": .autoIP, "ping": .ping, "driver": .driverTest,
        "paper": .paperSaving, "queue": .queuing,
    ]
}

/// State of the POS Printer Test tool, shared by its main view, Advanced and Net Monitor windows.
///
/// Every command fixes its destination when it is accepted: a ``POSRequest`` holds the
/// resolved target and the generation of the shared printer selection. ``POSLink`` refuses
/// the request, sending nothing, if the selection changed while it waited.
@MainActor public final class POSAppModel: ObservableObject {
    @Published public var settings: POSSettings { didSet { settingsChanged(oldValue) } }
    @Published public var tabs = [ContentBuffer(text: POSSamples.welcomeText.replacingOccurrences(of: "\r\n", with: "\n")),
                                  ContentBuffer(), ContentBuffer()]
    @Published public var tabIndex = 0
    @Published public var numbered = false
    @Published public var timestamp = false
    @Published public var autoSendCut = false
    @Published public private(set) var autoSending = false
    @Published public private(set) var autoSendProgress = AutoSend.Progress()
    /// The USB printer AutoSend resolved and pinned when it started.
    @Published public private(set) var autoSendDevice: USBPrinter?
    /// Sends running or waiting in the link's queue, plus a running connection test.
    @Published public private(set) var pendingWork = 0
    public var busy: Bool { pendingWork > 0 }
    @Published public var status = ""
    @Published public var mainSheet: POSSheet?
    @Published public var advancedSheet: POSSheet?
    /// The shared bar's USB choice: a printer ID, ``USBAutoDetect/anyPrinter`` or nil.
    @Published public var usbSelection: String? { didSet { if usbSelection != oldValue { retarget() } } }
    @Published public var localAddresses: [IPv4Interface] = []
    @Published public var localIP = ""
    @Published public var newIP = ""
    @Published public var newID = ""
    /// A network Set New IP waiting for Send Anyway, with the operation it would retry.
    @Published public var subnetPrompt: SubnetPrompt?
    @Published public var filePath: URL?
    @Published public var lastError: String?

    public let log: TrafficLog
    public let link: POSLink
    /// Net Monitor, kept here so closing the main window stops it.
    public let netMonitor: NetMonitorModel
    /// Ping's echo loop.
    public let ping: PingModel
    /// The sheet a launch flag opened, until it first appears: it shows its screen and
    /// starts no network or printer I/O by itself.
    private var launchSheet: POSSheet?
    /// Every send to the selected port runs through this gate.
    public let gate: PortGate
    /// Resolves the shared USB choice to one present printer; ``USBAutoDetect/anyPrinter``
    /// picks one. Set by ``AppModel``.
    public var resolveUSB: @MainActor () -> USBPrinter? = { nil }
    /// Whether work runs or waits on the current printer, so Port Settings may not change it.
    /// Set by ``AppModel``.
    public var isTargetLocked: @MainActor () -> Bool = { false }
    /// Called after every committed change of ``settings``, with the stored value. Set by
    /// ``AppModel``, which copies the bar's settings from it.
    public var settingsCommitted: @MainActor (POSSettings) -> Void = { _ in }
    private let factory: POSTransportFactory
    private var autoSendTask: Task<Void, Never>?
    private var autoSendStopReason: String?
    private let settingsURL: URL
    private var selection: Selection?

    /// What the user selected and, for a chosen USB printer, the attach it resolves to. A
    /// change starts a new generation, so another device on the same port is a new printer.
    private enum Selection: Equatable {
        case usb(String?, USBPrinter?)
        case other(POSTarget?)
    }

    public init(log: TrafficLog, gate: PortGate, settingsURL: URL = POSSettings.defaultURL, launchSheet: POSSheet? = nil,
                factory: @escaping POSTransportFactory = POSLink.systemFactory,
                pinger: @escaping LANTools.Pinger = LANTools.icmpPinger) {
        self.log = log
        self.gate = gate
        self.settingsURL = settingsURL
        self.factory = factory
        settings = POSSettings.load(from: settingsURL)
        link = POSLink(factory: factory, log: log)
        netMonitor = NetMonitorModel(factory: factory, log: log)
        ping = PingModel(pinger: pinger)
        mainSheet = launchSheet
        self.launchSheet = launchSheet
        let link = self.link
        // Another owner's work closes the port POS keeps open between sends.
        gate.setReleaser(.pos) { await link.close() }
        retarget()
    }

    // MARK: Settings

    /// Where a command accepted now would go. USB follows the live shared selection only, and
    /// ``USBAutoDetect/anyPrinter`` resolves to one concrete, present printer (pinned by its
    /// attach). USB without a selection has no target: nothing is sent to whichever printer
    /// happens to be first.
    public var target: POSTarget? {
        guard settings.port == .usb else { return settings.target }
        guard usbSelection != nil, let printer = resolveUSB(), printer.hasAttachIdentity else { return nil }
        return .usb(locationID: printer.locationID, interfaceNumber: printer.interfaceNumber, sessionID: printer.sessionID,
                    registryEntryID: printer.registryEntryID)
    }

    /// The destination and selection generation for a command accepted now. Inside a
    /// confirmed action, the destination its alert captured when it opened.
    public func request() -> POSRequest? {
        if let pin = DestinationPin.current { return pin.posRequest }
        return liveRequest()
    }

    /// The destination and selection generation of the live selection.
    public func liveRequest() -> POSRequest? {
        target.map { POSRequest(target: $0, generation: link.targetGeneration.current) }
    }

    private var currentSelection: Selection {
        guard settings.port == .usb else { return .other(settings.target) }
        let concrete = usbSelection.flatMap { $0 == USBAutoDetect.anyPrinter ? nil : resolveUSB() }
        return .usb(usbSelection, concrete)
    }

    /// The USB list changed: a chosen printer may now resolve to another attach.
    public func printersChanged() { retarget() }

    /// A new printer selection makes queued requests stale and closes the held port.
    private func retarget() {
        let now = currentSelection
        guard now != selection else { return }
        selection = now
        link.targetGeneration.advance()
        let target = self.target
        let link = self.link
        Task { await link.setTarget(target) }
    }

    private func settingsChanged(_ old: POSSettings) {
        guard settings != old else { return }
        settingsCommitted(settings)
        retarget()
        if netMonitor.running, settings.effectiveMonitorIP != netMonitor.host {
            netMonitor.stop(reason: "The monitor IP changed. Monitoring stopped.")
        }
        do { try settings.save(to: settingsURL) } catch { lastError = error.localizedDescription }
    }

    public var encoding: PrinterTextEncoding { settings.encoding }

    /// Whether `sheet` is appearing because a launch flag opened it. Answers true once.
    public func openedByLaunchFlag(_ sheet: POSSheet) -> Bool {
        guard launchSheet == sheet else { return false }
        launchSheet = nil
        return true
    }

    /// The Ping sheet appeared: ping the printer IP, as the original's `ping -t` did, unless
    /// a launch flag opened the sheet.
    public func pingAppeared() {
        ping.clear()
        if !openedByLaunchFlag(.ping) { startPing() }
    }

    public func startPing() {
        ping.start(host: settings.printerIP)
    }

    /// Start Net Monitor on the monitor IP from Net Settings.
    public func startNetMonitor() {
        netMonitor.start(host: settings.effectiveMonitorIP, timeout: settings.connectTimeout)
    }

    public var currentTab: ContentBuffer {
        get { tabs[tabIndex] }
        set { tabs[tabIndex] = newValue }
    }

    // MARK: Devices

    public func refreshLocalIP() {
        localAddresses = LANTools.localAddresses()
        if !localAddresses.contains(where: { $0.address == localIP }) { localIP = localAddresses.first?.address ?? "" }
    }

    // MARK: Sending

    /// Queue a send on the current port and report the outcome in the status line.
    /// The destination is fixed now; requests made while another send runs wait their turn
    /// in ``POSLink``'s queue. Returns whether every byte was written.
    @discardableResult
    public func send(_ steps: [POSStep], success: String? = nil) async -> Bool {
        guard let request = request() else {
            status = L("Select a port first")
            return false
        }
        return await send(steps, to: request, success: success)
    }

    /// Queue a send to a destination fixed earlier.
    @discardableResult
    public func send(_ steps: [POSStep], to request: POSRequest, success: String? = nil) async -> Bool {
        pendingWork += 1
        defer { pendingWork -= 1 }
        do {
            let link = self.link
            if let other = gate.waitingFor(.pos) { status = GateText.waiting(other) }
            let bytes = try await gate.run(.pos) { try await link.send(steps, to: request) }
            status = success ?? String(format: L("Sent %lld bytes"), Int64(bytes))
            return true
        } catch {
            report(error)
            return false
        }
    }

    @discardableResult
    public func send(_ data: Data, success: String? = nil) async -> Bool { await send([POSStep(data)], success: success) }
    @discardableResult
    public func send(_ writes: [Data], success: String? = nil) async -> Bool { await send(writes.steps, success: success) }

    /// Build bytes, reporting build errors without sending.
    @discardableResult
    public func send(success: String? = nil, _ build: () throws -> [POSStep]) async -> Bool {
        do { return await send(try build(), success: success) } catch {
            report(error)
            return false
        }
    }

    public func report(_ error: Error) {
        let text = Self.message(for: error)
        status = text
        log.append(error is GateBusyError ? .info : .error, Data(), note: text)
    }

    public nonisolated static func message(for error: Error) -> String {
        if let error = error as? GateBusyError { return MainActor.assumeIsolated { GateText.refusal(error) } }
        if error is POSLinkError { return L("The printer selection changed before this command was sent. Nothing was sent.") }
        if error is CancellationError { return TransportError.cancelled.userMessage }
        if let error = error as? TransportError { return error.userMessage }
        if let error = error as? POSError {
            switch error {
            case .emptyInput: return L("The input data is empty!")
            case .invalidHex: return L("Hexadecimal character input error!")
            case .unencodable(let cp): return String(format: L("Text cannot be encoded in code page %lld."), Int64(cp))
            case .outOfRange(let field, _, let range):
                return String(format: L("%@ must be between %lld and %lld."), field, Int64(range.lowerBound), Int64(range.upperBound))
            case .invalidAddress(let text): return String(format: L("“%@” is not a valid IPv4 address."), text)
            case .noBitmap: return L("Please open the bitmap!")
            case .bitmapLoadFailed: return L("Load bitmap failed!")
            case .bitmapNarrowerThanPrintWidth(let w, let r):
                return String(format: L("Bitmap width %lld is lower than the print width %lld."), Int64(w), Int64(r))
            case .bitmapTooLarge: return L("The bitmap is too large.")
            case .invalidKeyCode: return L("kc1 must be >= 32 and < 127")
            case .noPictures: return L("Please select a picture!")
            case .fileMissing(let path): return String(format: L("File does not exist: %@"), path)
            case .commandTooShort: return L("Input command is too short!")
            case .subnetMismatch(let local, let printer):
                return String(format: L("This Mac (%@) is not on the printer's subnet (%@)."), local, printer)
            case .noDeviceSelected: return L("Select a device first")
            }
        }
        return error.localizedDescription
    }

    // MARK: Main window actions

    public func printContent() async {
        guard !autoSending else {
            status = L("Stop AutoSend first")
            return
        }
        do {
            let payload = try currentTab.payload(encoding: encoding)
            let stamp = timestamp ? PrintJobBuilder.clockText(Date()) : nil
            let job = try PrintJobBuilder.job(payload: payload, copies: settings.copies, numbered: numbered,
                                              timestamp: stamp, encoding: encoding)
            await send(job)
        } catch { report(error) }
    }

    public func toggleHex() {
        do { currentTab = try currentTab.toggledHex(encoding: encoding) } catch { report(error) }
    }

    public func clearContent() {
        currentTab.text = ""
        autoSendProgress = AutoSend.Progress()
        status = ""
    }

    /// Start or stop AutoSend. The destination (and for USB the printer itself) is fixed for
    /// the whole run; a selection change makes the next tick stale and stops the run.
    public func setAutoSend(_ on: Bool) {
        if !on {
            autoSendTask?.cancel()
            return
        }
        guard !autoSending else { return }
        let payload: Data
        do { payload = try PrintJobBuilder.autoSendPayload(currentTab, cutPaper: autoSendCut, encoding: encoding) } catch {
            report(error)
            return
        }
        guard let request = request() else {
            status = L("Select a port first")
            return
        }
        autoSending = true
        autoSendStopReason = nil
        autoSendDevice = settings.port == .usb ? resolveUSB() : nil
        autoSendProgress = AutoSend.Progress()
        let link = self.link
        let cycle = settings.cycle
        let gate = self.gate
        autoSendTask = Task { [weak self] in
            // AutoSend holds the gate for its whole run, so G80 cannot write between ticks.
            let lease: GateLease
            do { lease = try await gate.begin(GateActivity(.pos, L("AutoSend"))) } catch {
                self?.finishAutoSend(error: error)
                return
            }
            defer { gate.end(lease) }
            // Each tick waits in the link's queue, so it never lands inside another window's send.
            let (_, error) = await AutoSend.run(cycleMilliseconds: cycle, payload: payload, send: { data in
                try await link.send([POSStep(data)], to: request)
            }, progress: { progress in
                await MainActor.run {
                    self?.autoSendProgress = progress
                    self?.status = String(format: L("Sent: %lld, bytes: %lld"), Int64(progress.count), Int64(progress.bytes))
                }
            })
            self?.finishAutoSend(error: error)
        }
    }

    private func finishAutoSend(error: Error?) {
        autoSending = false
        autoSendDevice = nil
        autoSendTask = nil
        if let reason = autoSendStopReason {
            status = reason
        } else if let error {
            report(error)
        } else {
            status = L("Automatic sending stopped")
        }
        autoSendStopReason = nil
    }

    /// Stop AutoSend and wait until its last tick finished, for example when its USB printer
    /// is unplugged or the window closes. `reason` replaces the usual status line.
    public func stopAutoSend(reason: String? = nil) async {
        guard let task = autoSendTask else { return }
        if let reason { autoSendStopReason = reason }
        task.cancel()
        await task.value
    }

    /// Fix a Set New IP now: the transport, the destination, the requested IP and the
    /// selection generation. Nil, with the reason in the status line, when it cannot be built.
    public func prepareNewIP() -> NewIPOperation? {
        do {
            let ip = try IPv4Octets.parse(newIP)
            let printer = try IPv4Octets.parse(settings.printerIP)
            let port = settings.port
            let accepted = request()
            let portRequest = port == .net ? nil : accepted
            if port != .net && portRequest == nil {
                status = L("Select a port first")
                return nil
            }
            return NewIPOperation(port: port, printerIP: printer, request: portRequest, newIP: ip,
                                  generation: accepted?.generation ?? link.targetGeneration.current,
                                  connectTimeout: .seconds(settings.connectTimeout))
        } catch {
            report(error)
            return nil
        }
    }

    /// Set New IP with the current values.
    public func setNewIP() async {
        guard let operation = prepareNewIP() else { return }
        await setNewIP(operation)
    }

    /// Run a Set New IP fixed earlier. It is refused, sending nothing, when the printer
    /// selection changed since it was fixed.
    public func setNewIP(_ operation: NewIPOperation, ignoreSubnet: Bool = false) async {
        // The generation is the one the request carries, so a confirmed operation is checked
        // against the selection its alert named.
        do {
            let (local, link) = (localAddresses.map(\.address), link)
            pendingWork += 1
            defer { pendingWork -= 1 }
            try await gate.run(.pos) {
                guard operation.generation == link.targetGeneration.current else { throw POSLinkError.staleTarget }
                try await LANTools.setNewIP(operation.newIP, port: operation.port, printerIP: operation.printerIP,
                                            localAddresses: local, ignoreSubnet: ignoreSubnet, link: link,
                                            portRequest: operation.request, connectTimeout: operation.connectTimeout)
            }
            settings.printerIP = operation.newIP.description
            status = L("Set successful!")
        } catch POSError.subnetMismatch(let local, let printer) {
            subnetPrompt = SubnetPrompt(
                operation: operation, message: Self.message(for: POSError.subnetMismatch(local: local, printer: printer)))
        } catch { report(error) }
    }

    /// Send Anyway: retry only the operation that raised the subnet warning.
    public func sendAnyway() async {
        guard let operation = subnetPrompt?.operation else { return }
        subnetPrompt = nil
        await setNewIP(operation, ignoreSubnet: true)
    }

    /// Fix a New ID now, like ``prepareNewIP()``.
    public func prepareNewID() -> NewIPOperation? {
        do {
            let id = try IPv4Octets.parse(newID)
            let printer = try IPv4Octets.parse(settings.printerIP)
            let port = settings.port
            let accepted = request()
            let portRequest = port == .net ? nil : accepted
            if port != .net && portRequest == nil {
                status = L("Select a port first")
                return nil
            }
            return NewIPOperation(port: port, printerIP: printer, request: portRequest, newIP: id,
                                  generation: accepted?.generation ?? link.targetGeneration.current,
                                  connectTimeout: .seconds(settings.connectTimeout))
        } catch {
            report(error)
            return nil
        }
    }

    /// New ID with the current values.
    public func setNewID() async {
        guard let operation = prepareNewID() else { return }
        await setNewID(operation)
    }

    /// Run a New ID fixed earlier (`newIP` holds the ID). Refused, sending nothing, when the
    /// printer selection changed since.
    public func setNewID(_ operation: NewIPOperation) async {
        do {
            let link = self.link
            pendingWork += 1
            defer { pendingWork -= 1 }
            try await gate.run(.pos) {
                guard operation.generation == link.targetGeneration.current else { throw POSLinkError.staleTarget }
                try await LANTools.newID(operation.newIP, port: operation.port, printerIP: operation.printerIP, link: link,
                                         portRequest: operation.request, connectTimeout: operation.connectTimeout)
            }
            status = L("Set successful!")
        } catch { report(error) }
    }

    /// Fix Auto Set IP's Save now: the device selected in its table is the destination, and
    /// the values typed are what it sends. Nil, with the reason in the status line, when a
    /// value is invalid.
    public func prepareAutoIPSave(device: AutoIPDevice, ip: String, mask: String, gateway: String,
                                  dhcp: Bool) -> AutoIPSave? {
        do {
            let (ip, mask, gateway) = (try IPv4Octets.parse(ip), try IPv4Octets.parse(mask), try IPv4Octets.parse(gateway))
            let packet = AutoIP.savePacket(mac: device.mac, ip: ip, mask: mask, gateway: gateway, dhcp: dhcp)
            let addresses = [ip, mask, gateway].map(\.description).joined(separator: " · ")
            return AutoIPSave(destination: String(format: L("%@ · %@"), device.macText, device.ip.description),
                              detail: dhcp ? "DHCP" : addresses, packet: packet)
        } catch {
            report(error)
            return nil
        }
    }

    /// Send a Save fixed earlier, as the original did: a UDP broadcast to port 9000 that only
    /// the device with that MAC applies.
    public func autoIPSave(_ save: AutoIPSave, exchange: DatagramExchange) async {
        do {
            log.append(.sent, save.packet, note: "UDP 255.255.255.255:9000")
            try await AutoIP.save(save.packet, exchange: exchange)
            status = L("Set successful!")
        } catch { report(error) }
    }

    /// Auto Set IP's Test Print: one write to the address typed in the sheet, queued behind
    /// every other POS send so it never lands inside a multi-step transfer.
    public func autoIPTestPrint(ip: String, chinese: Bool) async {
        let target = POSTarget.net(host: ip, port: LANTools.printPort, connectTimeout: .seconds(settings.connectTimeout))
        let link = self.link
        pendingWork += 1
        defer { pendingWork -= 1 }
        do {
            try await gate.run(.pos) { try await link.sendOnce(AutoIP.testPrintText(chinese: chinese), to: target) }
            status = L("Sent")
        } catch { report(error) }
    }

    public func connectTest() async {
        pendingWork += 1
        defer { pendingWork -= 1 }
        let ok = await LANTools.connectTest(host: settings.printerIP, timeout: .seconds(settings.connectTimeout),
                                            factory: factory)
        status = ok ? L("Connection successful") : L("Connection failed")
    }

    // MARK: Files

    public func newFile() {
        currentTab = ContentBuffer()
        filePath = nil
    }

    public func load(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let text = String(data: data, encoding: .utf8) ?? encoding.decode(data)
            currentTab = ContentBuffer(text: text.replacingOccurrences(of: "\r\n", with: "\n"))
            filePath = url
        } catch { report(error) }
    }

    /// Write the current tab to `url`: CRLF line ends in text mode, in the settings' encoding.
    public func save(to url: URL) {
        do {
            let text = currentTab.hexMode ? currentTab.text : currentTab.text.replacingOccurrences(of: "\n", with: "\r\n")
            try encoding.encode(text, unmappable: .question).write(to: url, options: .atomic)
            filePath = url
        } catch { report(error) }
    }

    public func closeFile() {
        filePath = nil
        currentTab = ContentBuffer()
    }

    /// Export the settings as a Printer.ini.
    public func exportSettings(to url: URL) {
        do {
            try settings.fileData().write(to: url, options: .atomic)
            status = L("Settings exported")
        } catch { report(error) }
    }
}

/// A Set New IP fixed when it was accepted.
public struct NewIPOperation: Equatable, Sendable {
    /// The transport chosen then.
    public let port: POSPort
    /// The printer address then: the admin port's destination over NET.
    public let printerIP: IPv4Octets
    /// The COM or USB destination, nil over NET.
    public let request: POSRequest?
    /// The address to set.
    public let newIP: IPv4Octets
    /// The shared selection's generation then.
    public let generation: UInt64
    /// The Port Settings connect timeout then.
    public let connectTimeout: Duration
}

/// The different-subnet warning and the operation Send Anyway retries.
public struct SubnetPrompt: Equatable, Sendable {
    /// The Set New IP that raised the warning.
    public let operation: NewIPOperation
    /// The warning text.
    public let message: String
}

/// Auto Set IP's Save, fixed when its confirmation opened.
public struct AutoIPSave: Sendable {
    /// The device selected in the sheet: MAC and current IP.
    public let destination: String
    /// The values sent.
    public let detail: String
    /// The Save packet.
    public let packet: Data
}
