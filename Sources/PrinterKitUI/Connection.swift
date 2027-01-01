import SwiftUI
import PrinterKit

/// A concrete device to open: what the connection bar resolves to when work starts.
public enum DeviceTarget: Equatable, Sendable {
    /// A serial callout path with its line settings.
    case serial(path: String, configuration: SerialConfiguration)
    /// One discovered USB printer, pinned by port, interface and attach.
    case usb(USBPrinter)
    /// Raw TCP. A nil timeout uses the transport's default.
    case tcp(host: String, port: UInt16, connectTimeout: Duration?)

    /// PrinterKit's serial, USB and TCP transports.
    public static let systemFactory: DeviceTransportFactory = { target in
        switch target {
        case .serial(let path, let configuration): return SerialTransport(path: path, configuration: configuration)
        case .usb(let printer): return USBPrinterTransport(printer: printer)
        case .tcp(let host, let port, let timeout?): return TCPTransport(host: host, port: port, connectTimeout: timeout)
        case .tcp(let host, let port, nil): return TCPTransport(host: host, port: port)
        }
    }
}

/// Creates the transport for a device. Tests substitute mocks or loopback.
public typealias DeviceTransportFactory = @Sendable (DeviceTarget) -> any PrinterTransport

/// Connection state for one window. Discovery never opens or probes a device.
@MainActor public final class PrinterConnection: ObservableObject {
    /// Transport picker selection.
    @Published public var kind: TransportKind = .usb
    /// Latest USB snapshot. Set it with ``setPrinters(_:)`` when another model owns discovery.
    @Published public private(set) var printers: [USBPrinter] = []
    /// Latest serial snapshot.
    @Published public private(set) var serialDevices: [SerialDevice] = []
    /// USB picker ID, or nil for any printer.
    @Published public var usbID: String?
    /// Explicit serial path. Empty means no selection.
    @Published public var serialPath = ""
    /// Applied to the next serial connection.
    @Published public var serialConfiguration = SerialConfiguration()
    /// IPv4 address or hostname of the next TCP connection.
    @Published public var host = ""
    /// Raw TCP port.
    @Published public var port: UInt16 = 9100
    /// Active transport. Nil while disconnected.
    @Published public private(set) var transport: (any PrinterTransport)?
    /// True while a connection or console action is in progress.
    @Published public private(set) var busy = false
    /// Log shared by the controls and active transport.
    public let log: TrafficLog
    /// Resolves the USB choice to one present printer when another model owns the choice
    /// (for example an any-printer selection). Nil uses ``usbID`` against ``printers``.
    public var resolveUSB: (@MainActor () -> USBPrinter?)?

    /// Create a disconnected session, optionally with an existing log.
    public init(log: TrafficLog? = nil) { self.log = log ?? TrafficLog() }

    /// The USB printer the bar selects.
    public var selectedUSB: USBPrinter? {
        if let resolveUSB { return resolveUSB() }
        return printers.first { usbID == nil || $0.id == usbID }
    }

    /// The device the bar selects, or nil when nothing usable is selected.
    public var selectedTarget: DeviceTarget? {
        switch kind {
        case .usb: return selectedUSB.map(DeviceTarget.usb)
        case .serial: return serialPath.isEmpty ? nil : .serial(path: serialPath, configuration: serialConfiguration)
        case .tcp:
            let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            return host.isEmpty || port == 0 ? nil : .tcp(host: host, port: port, connectTimeout: nil)
        default: return nil
        }
    }

    /// Whether the selected target can be opened.
    public var canConnect: Bool {
        switch kind {
        case .usb: return selectedUSB != nil
        case .serial: return serialDevices.contains { $0.path == serialPath }
        case .tcp: return !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && port > 0
        default: return false
        }
    }

    /// Refresh both device lists, preserving explicit selections.
    public func refresh() async {
        do {
            printers = try await USBPrinterTransport.discover()
            serialDevices = try await SerialTransport.discover()
        } catch { log.append(.error, Data(), note: error.localizedDescription) }
    }

    /// Replace the USB snapshot, for example from an auto-detect model's stream.
    public func setPrinters(_ list: [USBPrinter]) { printers = list }

    /// Refresh the serial list only. Ports are listed, never opened or selected.
    public func refreshSerialPorts() async {
        do { serialDevices = try await SerialTransport.discover() }
        catch { log.append(.error, Data(), note: error.localizedDescription) }
    }

    func monitor() async {
        await refresh()
        for await list in USBPrinterTransport.devices() {
            printers = list
            if let ports = try? await SerialTransport.discover() { serialDevices = ports }
        }
    }

    /// Where the connection is in its life cycle.
    public enum State: Equatable, Sendable {
        /// No transport and nothing in flight.
        case idle
        /// A transport is being opened; it is not usable yet.
        case opening
        /// ``transport`` is open.
        case connected
        /// Closing, or cancelling an open that is still in flight.
        case closing
    }

    /// The connection's life-cycle state.
    @Published public private(set) var state: State = .idle
    /// Identifies the current connection: it changes on every connect and disconnect, so a
    /// write prepared for one connection is refused on any later one.
    @Published public private(set) var connectionID: UInt64 = 0
    /// Whether the connection may open or write right now, for example only while the
    /// app holds a gate lease for it. Nil always allows.
    public var authorize: (@MainActor () -> Bool)?
    private var openTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?

    private var authorized: Bool { authorize?() ?? true }

    /// Open `selected` and attach the traffic log, without sending bytes. The connection never
    /// creates a transport itself: the caller chose the device. Refused unless idle and
    /// authorized. A ``disconnect()`` while opening wins: the transport is closed as soon as
    /// its open returns and never becomes ``transport``.
    package func connect(_ selected: any PrinterTransport) async {
        guard state == .idle, transport == nil, authorized else { return }
        connectionID += 1
        let current = connectionID
        state = .opening
        busy = true
        let log = self.log
        let task = Task { @MainActor [weak self] in
            await selected.setTrafficLog(log)
            do {
                try await selected.open()
                guard let self, current == self.connectionID, self.state == .opening, !Task.isCancelled,
                      self.authorized else {
                    await selected.close()
                    return
                }
                self.transport = selected
                self.state = .connected
                log.append(.info, Data(), note: String(localized: "Connected", bundle: .module) + " · " + selected.endpoint.displayName)
            } catch {
                await selected.close()
                guard let self, current == self.connectionID else { return }
                log.append(.error, Data(), note: (error as? TransportError)?.userMessage ?? error.localizedDescription)
            }
        }
        openTask = task
        await task.value
        guard current == connectionID else { return }
        openTask = nil
        if state == .opening { state = .idle }
        busy = false
    }

    /// Close the active session, or cancel and wait for an open still in flight. Calling it
    /// again, or while idle, does nothing; it returns once the connection is idle.
    public func disconnect() async {
        switch state {
        case .idle:
            return
        case .closing:
            await closeTask?.value
        case .opening, .connected:
            connectionID += 1
            state = .closing
            busy = true
            let opening = openTask
            let open = transport
            openTask = nil
            let task = Task { @MainActor [weak self] in
                opening?.cancel()
                await opening?.value
                if let open { await open.close() }
                guard let self else { return }
                if open != nil {
                    self.transport = nil
                    self.log.append(.info, Data(), note: String(localized: "Disconnected", bundle: .module))
                }
                self.state = .idle
                self.busy = false
            }
            closeTask = task
            await task.value
            closeTask = nil
        }
    }

    /// Write a user-confirmed sequence on the connection it was prepared for. Refused, with
    /// nothing written, unless that very connection is still open and authorized. Returns the
    /// write's failure, which is also logged.
    @discardableResult
    package func write(_ data: Data, connection: UInt64) async -> Error? {
        guard connection == connectionID else { return nil }
        return await run { try await $0.write(data) }
    }

    /// Wait briefly for a reply. Reads only.
    public func read() async {
        await run { transport in
            let reply = try await transport.read(upTo: 4096, timeout: .seconds(1))
            if reply.isEmpty { throw TransportError.timeout(operation: .read, expected: 1, count: 0, transferred: Data()) }
        }
    }

    @discardableResult
    private func run(_ body: (any PrinterTransport) async throws -> Void) async -> Error? {
        guard state == .connected, !busy, let transport, authorized else { return nil }
        busy = true
        defer { busy = false }
        var failure: Error?
        do { try await body(transport) } catch {
            failure = error
            log.append(.error, Data(), note: (error as? TransportError)?.userMessage ?? error.localizedDescription)
        }
        if state == .connected, !(await transport.isOpen) {
            self.transport = nil
            state = .idle
        }
        return failure
    }
}

/// USB printer picker, including an explicit any-port choice.
public struct USBPrinterPicker: View {
    @ObservedObject private var session: PrinterConnection
    /// Bind to the shared connection.
    public init(_ session: PrinterConnection) { self.session = session }
    /// Device list and port identities.
    public var body: some View {
        Picker(selection: $session.usbID) {
            Text("Any printer", bundle: .module).tag(nil as String?)
            ForEach(session.printers) { Text(verbatim: $0.displayName).tag(Optional($0.id)) }
            if let id = session.usbID, !session.printers.contains(where: { $0.id == id }) {
                Text(verbatim: id).tag(Optional(id))
            }
        } label: { Text("Printer", bundle: .module) }.labelsHidden()
    }
}

/// Serial callout and baud rate pickers.
public struct SerialDevicePicker: View {
    @ObservedObject private var session: PrinterConnection
    /// Bind to the shared connection.
    public init(_ session: PrinterConnection) { self.session = session }
    /// No port is selected automatically.
    public var body: some View {
        HStack {
            Picker(selection: $session.serialPath) {
                Text("Select port", bundle: .module).tag("")
                ForEach(session.serialDevices) { Text(verbatim: $0.path).tag($0.path) }
                if !session.serialPath.isEmpty, !session.serialDevices.contains(where: { $0.path == session.serialPath }) {
                    Text(verbatim: session.serialPath).tag(session.serialPath)
                }
            } label: { Text("Port", bundle: .module) }
            Picker(selection: $session.serialConfiguration.baud) {
                ForEach([1200,2400,4800,9600,19200,38400,57600,115200,128000,230400], id: \.self) {
                    Text(verbatim: String($0)).tag($0)
                }
            } label: { Text("Baud", bundle: .module) }.frame(width: 105)
        }.labelsHidden()
    }
}

/// IPv4 editor that highlights invalid input. The binding keeps the original text.
public struct IPv4Field: View {
    @Binding private var value: String
    private let allowHostnames: Bool
    /// Set allowHostnames for TCP targets that use DNS.
    public init(_ value: Binding<String>, allowHostnames: Bool = false) {
        _value = value
        self.allowHostnames = allowHostnames
    }
    /// Validate four canonical decimal octets. Use requireHost for the G80 first-octet rule.
    public static func isValid(_ value: String, requireHost: Bool = false) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && (!requireHost || parts[0] != "0") && parts.allSatisfy {
            guard let octet = UInt8($0) else { return false }
            return String(octet) == $0
        }
    }
    /// Numeric or hostname entry.
    public var body: some View {
        TextField(text: $value) {
            if allowHostnames { Text("Host", bundle: .module) } else { Text(verbatim: "IPv4") }
        }
        .foregroundStyle(value.isEmpty || allowHostnames || Self.isValid(value) ? Color.primary : Color.red)
    }
}

/// Shared transport switch, target controls and connection button.
public struct ConnectionBar: View {
    @ObservedObject private var session: PrinterConnection
    /// Bind to the shared connection.
    public init(_ session: PrinterConnection) { self.session = session }
    /// Monitors device snapshots for the lifetime of the bar.
    public var body: some View {
        HStack(spacing: 10) {
            Group {
                Picker(selection: $session.kind) {
                    Text(verbatim: "USB").tag(TransportKind.usb)
                    Text("Serial", bundle: .module).tag(TransportKind.serial)
                    Text(verbatim: "TCP").tag(TransportKind.tcp)
                } label: { Text("Connection", bundle: .module) }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                switch session.kind {
                case .usb: USBPrinterPicker(session)
                case .serial: SerialDevicePicker(session)
                default: IPv4Field($session.host, allowHostnames: true)
                }
                Button { Task { await session.refresh() } } label: {
                    Image(systemName: "arrow.clockwise").accessibilityLabel(Text("Refresh", bundle: .module))
                }
            }.disabled(session.transport != nil || session.busy)
            if session.busy { ProgressView().controlSize(.small) }
            if session.transport == nil {
                Button {
                    guard let target = session.selectedTarget else { return }
                    Task { await session.connect(DeviceTarget.systemFactory(target)) }
                } label: { Text("Connect", bundle: .module) }
                    .buttonStyle(.borderedProminent).disabled(!session.canConnect || session.busy)
            } else {
                Button { Task { await session.disconnect() } } label: { Text("Disconnect", bundle: .module) }
                    .disabled(session.busy)
            }
        }.task { await session.monitor() }
    }
}
