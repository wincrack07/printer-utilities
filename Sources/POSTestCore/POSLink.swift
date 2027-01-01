import Foundation
import PrinterKit

/// Where the current port sends.
public enum POSTarget: Equatable, Sendable {
    /// Serial callout path with its line settings.
    case serial(path: String, configuration: SerialConfiguration)
    /// USB printer class interface. Nil location selects the first available printer. A
    /// session ID or registry entry ID pins one attach of the device, so another device on
    /// the same port is refused.
    case usb(locationID: UInt32?, interfaceNumber: UInt8?, sessionID: UInt64? = nil, registryEntryID: UInt64? = nil)
    /// Raw TCP; `connectTimeout` is the Port Settings timeout (1…30 s).
    case net(host: String, port: UInt16, connectTimeout: Duration)

    /// Whether every write uses its own connection (NET, as in the original).
    public var connectsPerWrite: Bool { if case .net = self { return true } else { return false } }
}

/// Creates a transport for a target. Tests substitute a ``MockTransport``.
public typealias POSTransportFactory = @Sendable (POSTarget) -> any PrinterTransport

/// The generation of the shared destination. The app advances it on the main actor the
/// moment the user changes the printer; ``POSLink`` compares it after a request's turn comes.
public final class POSTargetGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    /// Generation zero.
    public init() {}

    /// The current generation.
    public var current: UInt64 { lock.withLock { value } }

    /// Start a new generation: requests accepted under earlier ones become stale.
    @discardableResult
    public func advance() -> UInt64 { lock.withLock { value += 1; return value } }
}

/// One command's destination, fixed when the command is accepted.
public struct POSRequest: Equatable, Sendable {
    /// Where the bytes go.
    public let target: POSTarget
    /// The shared destination's generation at acceptance, or nil for an explicit destination
    /// that does not follow the connection bar (Auto Set IP Test Print, the admin port).
    public let generation: UInt64?

    /// A request for `target`, valid while the shared generation stays `generation`.
    public init(target: POSTarget, generation: UInt64?) {
        self.target = target
        self.generation = generation
    }

    /// A temporary destination that does not follow the connection bar.
    public static func explicit(_ target: POSTarget) -> POSRequest { POSRequest(target: target, generation: nil) }
}

/// Why ``POSLink`` refused a request. Nothing was sent.
public enum POSLinkError: Error, Equatable, Sendable {
    /// The printer selection changed after the command was accepted.
    case staleTarget
}

/// The original's `send(buf, len)` on the selected port.
///
/// NET opens a fresh TCP connection for each write and closes it afterwards. COM and USB keep
/// the port open between writes and close it after five idle seconds (the original's timer 1),
/// so CUPS or other apps can use the printer.
///
/// Every `send` call runs alone and in call order: its steps, pauses, transport open and close
/// are never interleaved with another call's (AutoSend ticks, sheets, the main window and
/// one-off sends to a temporary destination share one queue). Target changes, ``close()`` and
/// the idle close wait for their turn in the same queue, so the port is never closed under a
/// send or between queued sends.
///
/// A ``POSRequest`` carries the destination fixed when its command was accepted. When its
/// turn comes, the link compares the request's generation with ``targetGeneration``
/// atomically and refuses a stale request with ``POSLinkError/staleTarget``.
public actor POSLink {
    /// Factory used by the app: PrinterKit's serial, USB and TCP transports.
    public static let systemFactory: POSTransportFactory = { target in
        switch target {
        case .serial(let path, let configuration): return SerialTransport(path: path, configuration: configuration)
        case .usb(let location, let interface, let session, let entry):
            return USBPrinterTransport(locationID: location, interfaceNumber: interface, sessionID: session,
                                       registryEntryID: entry)
        case .net(let host, let port, let timeout): return TCPTransport(host: host, port: port, connectTimeout: timeout)
        }
    }

    private let factory: POSTransportFactory
    private let log: TrafficLog?
    private let idleClose: Duration
    private var target: POSTarget?
    private var open: (any PrinterTransport)?
    private var openTarget: POSTarget?
    private var generation = 0
    /// The shared destination's generation, advanced by the app when the printer changes.
    public nonisolated let targetGeneration = POSTargetGeneration()
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - idleClose: idle time after which a COM/USB port is closed.
    public init(factory: @escaping POSTransportFactory = POSLink.systemFactory, log: TrafficLog? = nil,
                idleClose: Duration = .seconds(5)) {
        self.factory = factory
        self.log = log
        self.idleClose = idleClose
    }

    /// The current target.
    public var currentTarget: POSTarget? { target }

    /// Number of calls running or waiting in the queue.
    public var queuedCalls: Int { (locked ? 1 : 0) + waiters.count }

    /// Wait for the queue, first come first served.
    private func acquire() async {
        guard locked else {
            locked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Hand the queue to the next caller without unlocking in between.
    private func release() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }

    /// Select another target; an open port is closed first.
    public func setTarget(_ newTarget: POSTarget?) async {
        await acquire()
        defer { release() }
        guard newTarget != target else { return }
        await closePort()
        target = newTarget
    }

    /// Close an open COM/USB port after the queued sends.
    public func close() async {
        await acquire()
        defer { release() }
        await closePort()
    }

    private func closePort() async {
        generation += 1
        let port = open
        open = nil
        openTarget = nil
        if let port { await port.close() }
    }

    /// The held COM/USB port when it belongs to `target`, otherwise a new transport. NET gets
    /// a new connection for every write and leaves a held port alone.
    private func transport(for target: POSTarget) async throws -> any PrinterTransport {
        if !target.connectsPerWrite {
            if let open, openTarget == target {
                if await open.isOpen { return open }
                self.open = nil
                openTarget = nil
            } else if open != nil {
                await closePort()
            }
        }
        let link = factory(target)
        if let log { await link.setTrafficLog(log) }
        try await link.open()
        if !target.connectsPerWrite {
            open = link
            openTarget = target
        }
        return link
    }

    /// Send steps in order to the current target, honouring each pause. Returns the number of
    /// bytes written. Waits for earlier calls to finish first.
    @discardableResult
    public func send(_ steps: [POSStep], options: WriteOptions = WriteOptions(timeout: .seconds(30))) async throws -> Int {
        await acquire()
        generation += 1
        defer {
            scheduleIdleClose()
            release()
        }
        guard let target else { throw TransportError.notOpen }
        return try await write(steps, to: target, options: options)
    }

    /// Send steps to the request's destination once earlier calls finish. Refuses the request
    /// with ``POSLinkError/staleTarget``, sending nothing, when the shared destination changed
    /// after it was accepted.
    @discardableResult
    public func send(_ steps: [POSStep], to request: POSRequest,
                     options: WriteOptions = WriteOptions(timeout: .seconds(30))) async throws -> Int {
        await acquire()
        generation += 1
        defer {
            scheduleIdleClose()
            release()
        }
        if let accepted = request.generation, accepted != targetGeneration.current { throw POSLinkError.staleTarget }
        return try await write(steps, to: request.target, options: options)
    }

    /// One write on its own connection to a temporary destination (Auto Set IP Test Print,
    /// the admin port 4000), queued like every other send.
    public func sendOnce(_ data: Data, to target: POSTarget) async throws {
        try await send([POSStep(data)], to: .explicit(target))
    }

    private func write(_ steps: [POSStep], to target: POSTarget, options: WriteOptions) async throws -> Int {
        var total = 0
        do {
            for step in steps {
                try Task.checkCancellation()
                let link = try await transport(for: target)
                do {
                    try await link.write(step.data, options: options)
                } catch {
                    await link.close()
                    if !target.connectsPerWrite {
                        open = nil
                        openTarget = nil
                    }
                    throw error
                }
                if target.connectsPerWrite { await link.close() }
                total += step.data.count
                if step.pause > .zero { try await Task.sleep(for: step.pause) }
            }
        } catch is CancellationError {
            throw TransportError.cancelled
        }
        return total
    }

    /// Send several writes without pauses.
    @discardableResult
    public func send(_ writes: [Data]) async throws -> Int { try await send(writes.steps) }

    /// Send one write.
    @discardableResult
    public func send(_ data: Data) async throws -> Int { try await send([POSStep(data)]) }

    private func scheduleIdleClose() {
        guard open != nil else { return }
        let expected = generation
        let delay = idleClose
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            await self?.closeIfIdle(expected)
        }
    }

    /// Close only if no call ran, runs or waits since the timer was set.
    private func closeIfIdle(_ expected: Int) async {
        guard generation == expected, !locked else { return }
        locked = true
        defer { release() }
        await closePort()
    }

    /// One write on its own connection to another target, outside any queue. The app uses the
    /// queued ``sendOnce(_:to:)`` instead.
    public static func sendOnce(_ data: Data, to target: POSTarget, factory: POSTransportFactory = POSLink.systemFactory,
                                log: TrafficLog? = nil) async throws {
        let link = factory(target)
        if let log { await link.setTrafficLog(log) }
        try await link.open()
        do { try await link.write(data) } catch {
            await link.close()
            throw error
        }
        await link.close()
    }
}
