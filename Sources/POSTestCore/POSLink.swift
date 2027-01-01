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

/// One command's destination, fixed when the command was accepted, and the check that
/// decides, before every write, whether it may still be sent.
package struct POSRequest: Sendable {
    /// Where the bytes go. The link opens exactly this target; it never follows a later
    /// selection.
    package let target: POSTarget
    /// Runs when the request's turn in the queue comes, before each step that starts a new
    /// frame, and again after every asynchronous acquisition (the queue, a port open) before
    /// the write. Throwing refuses the rest: nothing more is opened or written.
    package let admit: @Sendable () async throws -> Void
    /// Set for a request whose bytes hold a credential: the payload stays out of the traffic
    /// log, which gets this note (with the byte count) instead.
    package let redaction: (@Sendable (Int) -> String)?

    /// A request for `target`, sent only while `admit` returns.
    package init(target: POSTarget, redaction: (@Sendable (Int) -> String)? = nil,
                 admit: @escaping @Sendable () async throws -> Void) {
        self.target = target
        self.redaction = redaction
        self.admit = admit
    }
}

/// A request that stopped after some of its steps were written: `sent` of `total` steps
/// reached the printer, then `reason` stopped it.
public struct POSPartialSend: Error, Sendable {
    /// Steps written.
    public let sent: Int
    /// Steps in the request.
    public let total: Int
    /// Bytes written.
    public let bytes: Int
    /// Why the rest was not sent.
    public let reason: any Error

    /// A partial send.
    public init(sent: Int, total: Int, bytes: Int, reason: any Error) {
        self.sent = sent
        self.total = total
        self.bytes = bytes
        self.reason = reason
    }
}

/// Why a request was refused. Nothing was sent.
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
/// one-off sends to a temporary destination share one queue). ``close()`` and the idle close
/// wait for their turn in the same queue, so the port is never closed under a send or between
/// queued sends.
///
/// There is no "current target": every call names its destination in a ``POSRequest``, and
/// the request's own check runs when its turn comes, before anything is opened or written.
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
    private var open: (any PrinterTransport)?
    private var openTarget: POSTarget?
    private var generation = 0
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - idleClose: idle time after which a COM/USB port is closed.
    package init(factory: @escaping POSTransportFactory = POSLink.systemFactory, log: TrafficLog? = nil,
                idleClose: Duration = .seconds(5)) {
        self.factory = factory
        self.log = log
        self.idleClose = idleClose
    }

    /// Number of calls running or waiting in the queue.
    package var queuedCalls: Int { (locked ? 1 : 0) + waiters.count }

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

    /// Close an open COM/USB port after the queued sends.
    package func close() async {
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
    /// a new connection for every write and leaves a held port alone. `logged` false keeps
    /// the traffic log off the transport (a credential).
    private func transport(for target: POSTarget, logged: Bool) async throws -> any PrinterTransport {
        if !target.connectsPerWrite {
            if let open, openTarget == target {
                if await open.isOpen {
                    await open.setTrafficLog(logged ? log : nil)
                    return open
                }
                self.open = nil
                openTarget = nil
            } else if open != nil {
                await closePort()
            }
        }
        let link = factory(target)
        if logged, let log { await link.setTrafficLog(log) }
        try await link.open()
        if !target.connectsPerWrite {
            open = link
            openTarget = target
        }
        return link
    }

    /// Send steps to the request's destination, in order and honouring each pause, once
    /// earlier calls finish. The request's ``POSRequest/admit`` runs when its turn comes,
    /// before every step that starts a frame and again after the port is acquired, right
    /// before the write. A step marked ``POSStep/continues`` and the steps after it up to the
    /// end of the frame are written without stopping once the frame started. Returns the
    /// number of bytes written; throws ``POSPartialSend`` when it stopped after a step was
    /// written.
    @discardableResult
    package func send(_ steps: [POSStep], to request: POSRequest,
                     options: WriteOptions = WriteOptions(timeout: .seconds(30))) async throws -> Int {
        await acquire()
        generation += 1
        defer {
            scheduleIdleClose()
            release()
        }
        let target = request.target
        let logged = request.redaction == nil
        var total = 0
        var written = 0
        var inFrame = false
        do {
            for step in steps {
                if !inFrame {
                    try Task.checkCancellation()
                    try await request.admit()
                }
                let link = try await transport(for: target, logged: logged)
                // The open (or the wait for the port) may have taken time: check again.
                if !inFrame {
                    do { try await request.admit() } catch {
                        if target.connectsPerWrite { await link.close() }
                        throw error
                    }
                }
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
                if let redaction = request.redaction {
                    log?.record(.sent, Data(), note: redaction(step.data.count))
                    if !target.connectsPerWrite, let log { await link.setTrafficLog(log) }
                }
                if target.connectsPerWrite { await link.close() }
                total += step.data.count
                written += 1
                inFrame = step.continues
                if step.pause > .zero {
                    if inFrame {
                        // Inside a frame the printer waits for the rest: the pause is kept
                        // even when the caller is cancelled.
                        let pause = step.pause
                        await Task.detached { try? await Task.sleep(for: pause) }.value
                    } else {
                        try await Task.sleep(for: step.pause)
                    }
                }
            }
        } catch {
            // Cancelled in the pause after the last step: everything was written.
            if written == steps.count { return total }
            let reason: any Error = error is CancellationError ? TransportError.cancelled : error
            if written > 0 { throw POSPartialSend(sent: written, total: steps.count, bytes: total, reason: reason) }
            throw reason
        }
        return total
    }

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
}
