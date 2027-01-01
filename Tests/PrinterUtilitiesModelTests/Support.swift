import Foundation
import XCTest
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// A Printer.ini in a fresh temporary folder, so tests never touch the user's settings.
func temporarySettingsURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("PrinterUtilitiesModelTests-" + UUID().uuidString, isDirectory: true)
        .appendingPathComponent("Printer.ini")
}

/// Poll a main-actor condition for up to three seconds.
@MainActor
func eventually(_ timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool) async -> Bool {
    let end = ContinuousClock.now + timeout
    while ContinuousClock.now < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// One ordered record of everything the fake transports did, across all of them.
final class Wire: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []
    private var _posTargets: [POSTarget] = []
    private var _deviceTargets: [DeviceTarget] = []
    /// Replies by request, for scripted printers (for example the G80 probe echo).
    var respond: @Sendable (Data) -> Data? = { _ in nil }
    /// Runs inside every `open()`, before the transport counts as open.
    var openHook: @Sendable (String) async throws -> Void = { _ in }
    /// Runs inside every write (and the write of an exchange), before the bytes count as written.
    var writeHook: @Sendable (String, Data) async -> Void = { _, _ in }
    /// Runs inside every write before the hook: a non-nil error fails the write, with nothing
    /// recorded, and the transport stays open (a device that stopped accepting data).
    var writeFailure: @Sendable (String, Data) -> (any Error)? = { _, _ in nil }
    /// Runs when a transport is given a traffic log.
    var logHook: @Sendable (String) -> Void = { _ in }

    func record(_ event: String) { lock.withLock { _events.append(event) } }
    private var _logged: [String] = []
    /// Transports that were given a traffic log.
    var logged: [String] { lock.withLock { _logged } }
    func recordLogged(_ label: String) { lock.withLock { _logged.append(label) } }
    var events: [String] { lock.withLock { _events } }
    var writes: [String] { events.filter { !$0.hasPrefix("open ") && !$0.hasPrefix("close ") } }
    var posTargets: [POSTarget] { lock.withLock { _posTargets } }
    var deviceTargets: [DeviceTarget] { lock.withLock { _deviceTargets } }

    var posFactory: POSTransportFactory {
        { [self] target in
            lock.withLock { _posTargets.append(target) }
            return FakeTransport(label: Wire.label(target), wire: self)
        }
    }

    var deviceFactory: DeviceTransportFactory {
        { [self] target in
            lock.withLock { _deviceTargets.append(target) }
            return FakeTransport(label: Wire.label(target), wire: self)
        }
    }

    static func label(_ target: POSTarget) -> String {
        switch target {
        case .usb(let location, let interface, let session, let entry):
            return String(format: "usb %08X/%d#%d", location ?? 0, interface ?? 0, session ?? 0)
                + (entry.map { "r\($0)" } ?? "")
        case .net(let host, let port, _): return "net \(host):\(port)"
        case .serial(let path, _): return "serial \(path)"
        }
    }

    static func label(_ target: DeviceTarget) -> String {
        switch target {
        case .usb(let p):
            return String(format: "usb %08X/%d#%d", p.locationID, p.interfaceNumber, p.sessionID ?? 0)
                + (p.registryEntryID.map { "r\($0)" } ?? "")
        case .tcp(let host, let port, _): return "net \(host):\(port)"
        case .serial(let path, _): return "serial \(path)"
        }
    }
}

/// A transport that records into a ``Wire`` and answers from its script.
actor FakeTransport: PrinterTransport {
    nonisolated let endpoint: TransportEndpoint
    private let label: String
    private let wire: Wire
    private var opened = false
    private var input = Data()
    /// The traffic log the transport was given: written bytes go to it, as PrinterKit's do.
    private var log: TrafficLog?

    init(label: String, wire: Wire) {
        self.label = label
        self.wire = wire
        endpoint = TransportEndpoint(kind: .mock, id: label, displayName: label)
    }

    var isOpen: Bool { opened }

    func open() async throws {
        if opened { return }
        try await wire.openHook(label)
        opened = true
        wire.record("open \(label)")
    }

    func close() async {
        if opened { wire.record("close \(label)") }
        opened = false
    }

    func write(_ data: Data, options: WriteOptions) async throws {
        guard opened else { throw TransportError.notOpen }
        if let failure = wire.writeFailure(label, data) { throw failure }
        await wire.writeHook(label, data)
        log?.record(.sent, data)
        wire.record("\(label) " + data.map { String(format: "%02X", $0) }.joined(separator: " "))
        if let reply = wire.respond(data) { input += reply }
    }

    func read(exactly count: Int, timeout: Duration) async throws -> Data {
        guard input.count >= count else {
            throw TransportError.timeout(operation: .read, expected: count, count: input.count, transferred: input)
        }
        defer { input.removeFirst(count) }
        return input.prefix(count)
    }

    func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data {
        let n = min(maxCount, input.count)
        defer { input.removeFirst(n) }
        return input.prefix(n)
    }

    func discardInput() async throws { input.removeAll() }

    func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data {
        try await write(request, options: .default)
        return responseLength == 0 ? Data() : try await read(exactly: responseLength, timeout: timeout)
    }

    func setTrafficLog(_ log: TrafficLog?) {
        self.log = log
        // Recorded before the hook runs, so a test waiting for it sees the hook reached.
        if log != nil { wire.recordLogged(label) }
        wire.logHook(label)
    }
}

/// Two USB printers with attach order, as discovery reports them.
let printerA = USBPrinter(vendorID: 0x0416, productID: 0x5011, product: "POS-80 A", locationID: 0x0110_0000,
                          interfaceNumber: 0, sessionID: 11)
let printerB = USBPrinter(vendorID: 0x0416, productID: 0x5011, product: "POS-80 B", locationID: 0x0120_0000,
                          interfaceNumber: 0, sessionID: 12)

/// A Printer.ini selecting a port, an IP and a USB location.
func iniData(port: POSPort, ip: String = "10.0.0.1", usbLocation: String = "") -> Data {
    Data("[Printer Address]\r\nIP=\(ip)\r\n[Printer Set]\r\nPort Select=\(port.rawValue)\r\n[Mac]\r\nUSBLocation=\(usbLocation)\r\n".utf8)
}

/// Defaults of their own, so tests never touch the test runner's domain.
func temporaryDefaults() -> UserDefaults {
    UserDefaults(suiteName: "PrinterUtilitiesModelTests-" + UUID().uuidString)!
}

/// The app with fake transports and no real discovery. A nil tool opens Home. Home's Find
/// answers with `found`, never the network.
@MainActor
func makeApp(_ wire: Wire, tool: Tool? = .pos, defaults: UserDefaults = temporaryDefaults(),
             found: [Data] = [], interfaces: Interfaces = Interfaces(), spooler: FakeSpooler = FakeSpooler(),
             settingsURL: URL = temporarySettingsURL()) -> AppModel {
    var environment = AppEnvironment()
    environment.posTransports = wire.posFactory
    environment.deviceTransports = wire.deviceFactory
    environment.usbSnapshots = { AsyncStream { $0.finish() } }
    environment.usbDiscover = { [] }
    environment.defaults = defaults
    environment.datagrams = { interface in
        { payload, host, port, _, _ in
            interfaces.sent(payload, host: host, port: port, from: interface)
            return found
        }
    }
    environment.interfaces = { interfaces.list }
    environment.spooler = spooler.spooler
    return AppModel(settingsURL: settingsURL, tool: tool, environment: environment)
}

/// Local interfaces the fake system reports, and the datagrams “sent” from them. Nothing
/// reaches the network.
final class Interfaces: @unchecked Sendable {
    private let lock = NSLock()
    private var _list: [IPv4Interface]
    private var _datagrams: [(payload: Data, host: String, port: UInt16, interface: IPv4Interface?)] = []
    init(_ list: [IPv4Interface] = []) { _list = list }
    var list: [IPv4Interface] {
        get { lock.withLock { _list } }
        set { lock.withLock { _list = newValue } }
    }
    var datagrams: [(payload: Data, host: String, port: UInt16, interface: IPv4Interface?)] { lock.withLock { _datagrams } }
    func sent(_ payload: Data, host: String, port: UInt16, from interface: IPv4Interface?) {
        lock.withLock { _datagrams.append((payload, host, port, interface)) }
    }
}

/// A print spooler that records jobs instead of submitting them.
final class FakeSpooler: @unchecked Sendable {
    private let lock = NSLock()
    private var _queues: [String]
    private var _defaultQueue: String?
    private var _jobs: [(queue: String, title: String)] = []
    private var _dialogs: [(queue: String, title: String)] = []
    /// Print dialogs “shown”: none is.
    var dialogs: [(queue: String, title: String)] { lock.withLock { _dialogs } }
    /// Runs inside the default-queue lookup, before it answers.
    var defaultHook: @Sendable () async -> Void = {}
    init(queues: [String] = [], defaultQueue: String? = nil) {
        _queues = queues
        _defaultQueue = defaultQueue
    }
    var queues: [String] {
        get { lock.withLock { _queues } }
        set { lock.withLock { _queues = newValue } }
    }
    var jobs: [(queue: String, title: String)] { lock.withLock { _jobs } }
    var spooler: DriverSpooler {
        DriverSpooler(queues: { [self] in queues }, defaultQueue: { [self] in
            await defaultHook()
            return lock.withLock { _defaultQueue }
        }, submit: { [self] _, queue, title in
            lock.withLock { _jobs.append((queue, title)) }
            return "request id is \(queue)-1"
        }, dialog: { [self] _, queue, title in
            lock.withLock { _dialogs.append((queue, title)) }
        })
    }
}

/// A barrier a fake can block on: `entered` becomes true when the first caller arrives; every
/// caller waits until `release()`.
final class Barrier: @unchecked Sendable {
    private let lock = NSLock()
    private var _entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var entered: Bool { lock.withLock { _entered } }
    func wait() async {
        await withCheckedContinuation { continuation in
            let resume = lock.withLock { () -> Bool in
                _entered = true
                if released { return true }
                waiters.append(continuation)
                return false
            }
            if resume { continuation.resume() }
        }
    }
    /// Block the calling thread (a synchronous hook) until `release()`.
    func block() {
        let semaphore = DispatchSemaphore(value: 0)
        let wait = lock.withLock { () -> Bool in
            _entered = true
            if released { return false }
            blocked.append(semaphore)
            return true
        }
        if wait { semaphore.wait() }
    }
    private var blocked: [DispatchSemaphore] = []
    func release() {
        let (pending, threads) = lock.withLock { () -> ([CheckedContinuation<Void, Never>], [DispatchSemaphore]) in
            released = true
            defer {
                waiters = []
                blocked = []
            }
            return (waiters, blocked)
        }
        pending.forEach { $0.resume() }
        threads.forEach { $0.signal() }
    }
}

/// Wait until every traffic log record made so far has reached the log.
@MainActor
func drain(_ log: TrafficLog) async -> Bool {
    let marker = "drain-" + UUID().uuidString
    log.record(.info, Data(), note: marker)
    return await eventually { log.entries.contains { $0.note == marker } }
}

extension AppModel {
    /// Where a POS command accepted now would go.
    var posDestination: PrinterDestination? {
        try? dispatch.acceptSelected(.pos(POSPayload(steps: [], success: nil, effect: .none)), owner: .pos, detail: nil,
                                     route: dispatch.posRoute).destination
    }

    /// Open and close the transport a G80 action accepted now would use.
    func openG80() async throws {
        let operation = try XCTUnwrap(g80.prepare(.send([])))
        let link = try dispatch.transport(for: operation)
        try await link.open()
        await link.close()
    }
}
