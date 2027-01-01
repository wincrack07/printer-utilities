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
/// Every command is a ``PrinterOperation`` accepted when it is clicked, or when its
/// confirmation opens: the destination and the exact bytes are fixed then. The dispatch
/// refuses it, sending nothing, if the printer selection changed or the window closed
/// while it waited.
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
    @Published public var localAddresses: [IPv4Interface] = []
    @Published public var localIP = ""
    @Published public var newIP = ""
    @Published public var newID = ""
    /// A network Set New IP waiting for Send Anyway, with the operation it would retry.
    @Published public var subnetPrompt: SubnetPrompt?
    @Published public var filePath: URL?
    @Published public var lastError: String?

    public let log: TrafficLog
    /// Accepts and checks every write.
    public let dispatch: PrinterDispatch
    /// Net Monitor, kept here so closing the main window stops it.
    public let netMonitor: NetMonitorModel
    /// Ping's echo loop.
    public let ping: PingModel
    /// The sheet a launch flag opened, until it first appears: it shows its screen and
    /// starts no network or printer I/O by itself.
    private var launchSheet: POSSheet?
    /// Every send to the selected port runs through this gate.
    public var gate: PortGate { dispatch.gate }
    /// Whether work runs or waits on the current printer, so Port Settings may not change it.
    /// Set by ``AppModel``.
    public var isTargetLocked: @MainActor () -> Bool = { false }
    /// Called after every committed change of ``settings``, with the stored value. Set by
    /// ``AppModel``, which copies the bar's settings from it.
    public var settingsCommitted: @MainActor (POSSettings) -> Void = { _ in }
    private var autoSendTask: Task<Void, Never>?
    private var autoSendStopReason: String?
    private let settingsURL: URL

    init(log: TrafficLog, dispatch: PrinterDispatch, settingsURL: URL = POSSettings.defaultURL, launchSheet: POSSheet? = nil,
         pinger: @escaping LANTools.Pinger = LANTools.icmpPinger) {
        self.log = log
        self.dispatch = dispatch
        self.settingsURL = settingsURL
        settings = POSSettings.load(from: settingsURL)
        netMonitor = NetMonitorModel(dispatch: dispatch)
        ping = PingModel(pinger: pinger)
        mainSheet = launchSheet
        self.launchSheet = launchSheet
    }

    // MARK: Settings

    private func settingsChanged(_ old: POSSettings) {
        guard settings != old else { return }
        settingsCommitted(settings)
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

    // MARK: Accepting work

    /// Accept `steps` for the bar's printer now. Nil, with the reason in the status line,
    /// when no port is usable. `detail` is what the confirmation shows; build it from the
    /// same values as the bytes.
    public func prepare(_ steps: [POSStep], detail: String? = nil, success: String? = nil,
                        effect: POSEffect = .none) -> PrinterOperation? {
        accept(.pos(POSPayload(steps: steps, success: success, effect: effect)), detail: detail, route: dispatch.posRoute)
    }

    public func prepare(_ data: Data, detail: String? = nil, success: String? = nil, effect: POSEffect = .none) -> PrinterOperation? {
        prepare([POSStep(data)], detail: detail, success: success, effect: effect)
    }

    public func prepare(_ writes: [Data], detail: String? = nil, success: String? = nil) -> PrinterOperation? {
        prepare(writes.steps, detail: detail, success: success)
    }

    /// Build the bytes now and accept them; build errors are reported and nothing is accepted.
    public func prepare(detail: String? = nil, success: String? = nil, effect: POSEffect = .none,
                        _ build: () throws -> [POSStep]) -> PrinterOperation? {
        do { return prepare(try build(), detail: detail, success: success, effect: effect) } catch {
            report(error)
            return nil
        }
    }

    private func accept(_ command: PrinterCommand, detail: String?, sensitive: Bool = false,
                        route: (PrinterAddress) -> PrinterDestination?) -> PrinterOperation? {
        do { return try dispatch.acceptSelected(command, owner: .pos, detail: detail, sensitive: sensitive, route: route) } catch {
            report(error)
            return nil
        }
    }

    // MARK: Sending

    /// Run an accepted operation: queued behind the link's other sends, then sent to exactly
    /// its destination, or refused when the selection changed or the window closed. Returns
    /// whether every byte was written.
    @discardableResult
    public func run(_ operation: PrinterOperation) async -> Bool {
        guard case .pos = operation.command else { return false }
        do {
            _ = try await attempt(operation)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Run an accepted operation like ``run(_:)``, but throw instead of showing the error,
    /// so Home can word it. Returns the number of bytes written.
    @discardableResult
    public func attempt(_ operation: PrinterOperation) async throws -> Int {
        guard case .pos(let payload) = operation.command else { throw OperationRefused.noPrinter }
        pendingWork += 1
        defer { pendingWork -= 1 }
        let dispatch = self.dispatch
        if let other = gate.waitingFor(.pos) { status = GateText.waiting(other) }
        let bytes = try await gate.run(.pos) { try await dispatch.sendPOS(operation) }
        switch payload.effect {
        case .none: break
        case .printerIP(let ip): settings.printerIP = ip.description
        case .dipSwitch(let model, let value): settings.setDIPSwitch(value, for: model)
        }
        status = payload.success ?? String(format: L("Sent %lld bytes"), Int64(bytes))
        return bytes
    }

    /// Accept now, then run in the background: for buttons.
    public func submit(_ operation: PrinterOperation?) {
        guard let operation else { return }
        Task { await run(operation) }
    }

    /// Accept `steps` now and send them. Returns whether every byte was written.
    @discardableResult
    public func send(_ steps: [POSStep], success: String? = nil) async -> Bool {
        guard let operation = prepare(steps, success: success) else { return false }
        return await run(operation)
    }

    @discardableResult
    public func send(_ data: Data, success: String? = nil) async -> Bool { await send([POSStep(data)], success: success) }
    @discardableResult
    public func send(_ writes: [Data], success: String? = nil) async -> Bool { await send(writes.steps, success: success) }

    /// Build bytes, reporting build errors without sending.
    @discardableResult
    public func send(success: String? = nil, _ build: () throws -> [POSStep]) async -> Bool {
        guard let operation = prepare(success: success, build) else { return false }
        return await run(operation)
    }

    public func report(_ error: Error) {
        if error as? OperationRefused == .windowClosed { return }
        let text = Self.message(for: error)
        status = text
        log.append(error is GateBusyError ? .info : .error, Data(), note: text)
    }

    public nonisolated static func message(for error: Error) -> String {
        if let error = error as? GateBusyError { return MainActor.assumeIsolated { GateText.refusal(error) } }
        if let error = error as? OperationRefused {
            switch error {
            case .noPrinter: return L("Select a port first")
            case .destinationChanged, .windowClosed:
                return L("The printer selection changed before this command was sent. Nothing was sent.")
            }
        }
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

    /// Print the current tab, with the bytes and the printer fixed now.
    public func preparePrint() -> PrinterOperation? {
        guard !autoSending else {
            status = L("Stop AutoSend first")
            return nil
        }
        return prepare {
            let payload = try currentTab.payload(encoding: encoding)
            let stamp = timestamp ? PrintJobBuilder.clockText(Date()) : nil
            return try PrintJobBuilder.job(payload: payload, copies: settings.copies, numbered: numbered,
                                           timestamp: stamp, encoding: encoding).steps
        }
    }

    public func printContent() async {
        guard let operation = preparePrint() else { return }
        await run(operation)
    }

    public func toggleHex() {
        do { currentTab = try currentTab.toggledHex(encoding: encoding) } catch { report(error) }
    }

    public func clearContent() {
        currentTab.text = ""
        autoSendProgress = AutoSend.Progress()
        status = ""
    }

    /// Start or stop AutoSend. One operation, accepted now, is sent on every tick: the
    /// printer and the bytes are fixed for the whole run, and a selection change makes the
    /// next tick stale and stops the run.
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
        guard let operation = prepare(payload) else { return }
        autoSending = true
        autoSendStopReason = nil
        if case .usb(let printer) = operation.destination { autoSendDevice = printer } else { autoSendDevice = nil }
        autoSendProgress = AutoSend.Progress()
        let dispatch = self.dispatch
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
            let (_, error) = await AutoSend.run(cycleMilliseconds: cycle, payload: payload, send: { _ in
                _ = try await dispatch.sendPOS(operation)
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

    // MARK: Confirmations

    /// DHCP Open or Close. Both commands also carry a fixed fallback address, mask and
    /// gateway, which the confirmation shows from the very bytes sent.
    public func prepareDHCP(enabled: Bool) -> PrinterOperation? {
        let data = POSCommand.dhcp(enabled: enabled)
        let fallback = Array(data.suffix(12))
        let addresses = stride(from: 0, to: 12, by: 4).map { i in
            fallback[i..<(i + 4)].map(String.init).joined(separator: ".")
        }.joined(separator: " · ")
        return prepare(data, detail: String(format: L("Fallback: %@"), addresses))
    }

    /// Net Settings commands built from one snapshot of the sheet's values, so the
    /// confirmation and the bytes cannot disagree.
    public func prepareNet(detail: (NetSettings) -> String?, _ build: (NetSettings) throws -> Data) -> PrinterOperation? {
        let net = settings.net
        return prepare(detail: detail(net)) { [POSStep(try build(net))] }
    }

    /// CMD Set: the Wi-Fi command typed now. The confirmation hides credentials.
    public func prepareWiFiCommand() -> PrinterOperation? {
        let net = settings.net
        let encoding = self.encoding
        return prepare(detail: Self.redacted(wifiCommand: net.command)) { [POSStep(try net.commandSetCommand(encoding: encoding))] }
    }

    /// A Wi-Fi module command with its credentials hidden: the key of `AT+LAP=ssid,key,…`,
    /// and every argument of a command whose name mentions a key or password.
    public nonisolated static func redacted(wifiCommand command: String) -> String {
        guard let equals = command.firstIndex(of: "=") else { return command }
        let name = command[..<equals].uppercased()
        var arguments = command[command.index(after: equals)...].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        if name.hasSuffix("LAP"), arguments.count > 1 {
            arguments[1] = G80Command.redacted
        } else if ["KEY", "PSK", "PASS", "PWD"].contains(where: name.contains) {
            arguments = arguments.map { _ in G80Command.redacted }
        }
        return String(command[...equals]) + arguments.joined(separator: ",")
    }

    /// NV graphics under kc1/kc2: kc2 must be one byte, checked before the confirmation opens,
    /// which shows the values sent.
    public func prepareGraphic(kc1: Int, kc2: Int, success: String? = nil,
                               _ build: (Int, UInt8) throws -> [POSStep]) -> PrinterOperation? {
        guard let key2 = UInt8(exactly: kc2) else {
            report(POSError.outOfRange(field: "kc2", value: kc2, range: 0...255))
            return nil
        }
        return prepare(detail: "kc1 \(kc1) · kc2 \(key2)", success: success) { try build(kc1, key2) }
    }

    // MARK: Network administration

    /// Over NET the admin commands go to the printer IP's admin port; over COM or USB to the
    /// selected port. The command matches the port the printer resolves to.
    private func adminRoute(_ port: POSPort) -> (PrinterAddress) -> PrinterDestination? {
        let timeout = Duration.seconds(settings.connectTimeout)
        return { [dispatch] address in
            switch (port, address) {
            case (.net, .network(let host)):
                return IPv4Octets(host) == nil ? nil : .tcp(host: host, port: NetMonitor.port, connectTimeout: timeout)
            case (.usb, .usb), (.com, .serial): return dispatch.posRoute(address)
            default: return nil
            }
        }
    }

    /// Fix a Set New IP now: the printer, the port and the bytes for the address typed now.
    /// Nil, with the reason in the status line, when it cannot be built.
    public func prepareNewIP() -> PrinterOperation? {
        do {
            let ip = try IPv4Octets.parse(newIP)
            let port = settings.port
            let payload = POSPayload(steps: [POSStep(LANTools.setNewIPCommand(ip, port: port))],
                                     success: L("Set successful!"), effect: .printerIP(ip))
            return accept(.pos(payload), detail: ip.description, route: adminRoute(port))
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

    /// Run a Set New IP fixed earlier. Over NET, a Mac on another subnet raises the warning
    /// that Send Anyway answers with this very operation.
    public func setNewIP(_ operation: PrinterOperation, ignoreSubnet: Bool = false) async {
        if case .tcp(let host, _, _) = operation.destination, let printer = IPv4Octets(host) {
            do {
                try LANTools.checkSubnet(printer: printer, localAddresses: localAddresses.map(\.address),
                                         ignoreSubnet: ignoreSubnet)
            } catch {
                subnetPrompt = SubnetPrompt(operation: operation, message: Self.message(for: error))
                return
            }
        }
        await run(operation)
    }

    /// Send Anyway: retry only the operation that raised this warning.
    public func sendAnyway(_ prompt: SubnetPrompt) async {
        if subnetPrompt?.id == prompt.id { subnetPrompt = nil }
        await setNewIP(prompt.operation, ignoreSubnet: true)
    }

    /// Fix a New ID now, like ``prepareNewIP()``.
    public func prepareNewID() -> PrinterOperation? {
        do {
            let id = try IPv4Octets.parse(newID)
            let port = settings.port
            let payload = POSPayload(steps: [POSStep(LANTools.newIDCommand(id, port: port))],
                                     success: L("Set successful!"), effect: .none)
            return accept(.pos(payload), detail: id.description, route: adminRoute(port))
        } catch {
            report(error)
            return nil
        }
    }

    /// New ID with the current values.
    public func setNewID() async {
        guard let operation = prepareNewID() else { return }
        await run(operation)
    }

    /// Fix Auto Set IP's Save now: the device selected in its table is the destination, and
    /// the values typed are what it sends. Nil, with the reason in the status line, when a
    /// value is invalid.
    public func prepareAutoIPSave(device: AutoIPDevice, ip: String, mask: String, gateway: String,
                                  dhcp: Bool) -> PrinterOperation? {
        do {
            let (ip, mask, gateway) = (try IPv4Octets.parse(ip), try IPv4Octets.parse(mask), try IPv4Octets.parse(gateway))
            let packet = AutoIP.savePacket(mac: device.mac, ip: ip, mask: mask, gateway: gateway, dhcp: dhcp)
            let addresses = [ip, mask, gateway].map(\.description).joined(separator: " · ")
            return try dispatch.acceptExplicit(
                .autoIPSave(packet), owner: .pos, destination: .datagram(host: "255.255.255.255", port: AutoIP.port),
                name: String(format: L("%@ · %@"), device.macText, device.ip.description),
                detail: dhcp ? "DHCP · " + addresses : addresses)
        } catch {
            report(error)
            return nil
        }
    }

    /// Send a Save fixed earlier, as the original did: a UDP broadcast to port 9000 that only
    /// the device with that MAC applies.
    public func autoIPSave(_ operation: PrinterOperation) async {
        let interface = localAddresses.first { $0.address == localIP }
        await autoIPSave(operation, exchange: AutoIP.udpExchange(interface: interface))
    }

    /// ``autoIPSave(_:)`` over `exchange`.
    public func autoIPSave(_ operation: PrinterOperation, exchange: DatagramExchange) async {
        do {
            try await dispatch.sendDatagram(operation, exchange: exchange)
            status = L("Set successful!")
        } catch { report(error) }
    }

    /// Auto Set IP's Test Print: one write to the address typed in the sheet, accepted now
    /// and queued behind every other POS send so it never lands inside a multi-step transfer.
    public func autoIPTestPrint(ip: String, chinese: Bool) async {
        let operation: PrinterOperation
        do {
            _ = try IPv4Octets.parse(ip)
            operation = try dispatch.acceptExplicit(
                .pos(POSPayload(steps: [POSStep(AutoIP.testPrintText(chinese: chinese))], success: L("Sent"), effect: .none)),
                owner: .pos, destination: .tcp(host: ip, port: LANTools.printPort, connectTimeout: .seconds(settings.connectTimeout)),
                name: ip, detail: nil)
        } catch {
            report(error)
            return
        }
        await run(operation)
    }

    public func connectTest() async {
        pendingWork += 1
        defer { pendingWork -= 1 }
        let ok = await dispatch.connectTest(host: settings.printerIP, timeout: .seconds(settings.connectTimeout))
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

/// The different-subnet warning and the Set New IP that Send Anyway retries.
public struct SubnetPrompt: Identifiable, Sendable {
    /// The Set New IP that raised the warning.
    public let operation: PrinterOperation
    /// The warning text.
    public let message: String
    public var id: UInt64 { operation.id }
}
