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
    /// Told when a frame starts (true) and when it ended (false), so a window close or quit
    /// can wait for it.
    package let frame: (@Sendable (Bool) async -> Void)?
    /// Told when a frame that passed its last check ended without every byte confirmed (any
    /// failure, even of its first write), before the frame counts as ended and before the next
    /// queued call runs, so work queued behind it can be refused.
    package let interrupted: (@Sendable () async -> Void)?

    /// A request for `target`, sent only while `admit` returns.
    package init(target: POSTarget, redaction: (@Sendable (Int) -> String)? = nil,
                 frame: (@Sendable (Bool) async -> Void)? = nil,
                 interrupted: (@Sendable () async -> Void)? = nil,
                 admit: @escaping @Sendable () async throws -> Void) {
        self.target = target
        self.redaction = redaction
        self.frame = frame
        self.interrupted = interrupted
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
    /// before the write. A frame (a step marked ``POSStep/frame``, with the steps it
    /// ``POSStep/continues``) that passed those checks is sent to the end, with its pauses and
    /// the connections it opens, even if the caller is cancelled; any failure after its last
    /// check (a transport error, the deadline, a serial drain that did not finish) throws
    /// ``FrameInterrupted``, after ``POSRequest/interrupted`` ran. Over serial a step's deadline
    /// is at least its bytes at the line rate plus 10 s (``serialDeadline(bytes:configuration:)``). A step whose bytes hold an NV definition or erasure
    /// (``NVDefinition``) is a frame even when it is not marked as one.
    /// Returns the number of bytes written; throws ``POSPartialSend`` when it stopped after a
    /// step was written.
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
        var total = 0
        var written = 0
        do {
            var index = 0
            while index < steps.count {
                // One frame: this step and every step it continues.
                var end = index
                while steps[end].continues, end + 1 < steps.count { end += 1 }
                let group = Array(steps[index...end])
                // A step is a frame when it is marked as one, or when its bytes hold an NV
                // definition or erasure however they were built (free-form bytes, a file).
                let frame = group.count > 1 || steps[index].frame || NVDefinition.found(in: steps[index].data)
                try Task.checkCancellation()
                try await request.admit()
                let link = try await transport(for: target, logged: request.redaction == nil)
                // The open (or the wait for the port) may have taken time: check again.
                do {
                    try await request.admit()
                    try Task.checkCancellation()
                } catch {
                    if target.connectsPerWrite { await link.close() }
                    throw error
                }
                if frame {
                    // Past the last check: the printer must get the whole frame, so the caller's
                    // cancellation does not reach it.
                    await request.frame?(true)
                    let result = await Task { () -> Result<Int, any Error> in
                        do { return .success(try await self.write(group, first: link, request: request, options: options)) } catch {
                            return .failure(error)
                        }
                    }.value
                    if case .failure = result { await request.interrupted?() }
                    await request.frame?(false)
                    let sent = try result.get()
                    total += sent
                    written += group.count
                } else {
                    total += try await write(group[0], on: link, request: request, options: options)
                    written += 1
                    if group[0].pause > .zero { try await Task.sleep(for: group[0].pause) }
                }
                index = end + 1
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

    /// One step's write on `link`, logged or redacted as the request asks. Closes a NET
    /// connection after the write, and a failed port.
    private func write(_ step: POSStep, on link: any PrinterTransport, request: POSRequest,
                       options: WriteOptions) async throws -> Int {
        let target = request.target
        var options = options
        if case .serial(_, let configuration) = target {
            options.timeout = max(options.timeout, Self.serialDeadline(bytes: step.data.count, configuration: configuration))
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
        return step.data.count
    }

    /// The steps of one frame, from its first write to the end, with every pause. Runs in a
    /// task of its own, so nothing cancels it; a failure after the first byte throws
    /// ``FrameInterrupted`` with the frame's bytes written.
    private func write(_ group: [POSStep], first: any PrinterTransport, request: POSRequest,
                       options: WriteOptions) async throws -> Int {
        let frameBytes = group.reduce(0) { $0 + $1.data.count }
        var options = options
        options.frame = true
        var sent = 0
        for (offset, step) in group.enumerated() {
            do {
                let link = offset == 0 ? first : try await transport(for: request.target, logged: request.redaction == nil)
                sent += try await write(step, on: link, request: request, options: options)
            } catch let error as FrameInterrupted {
                if error.deliveryUnknown { throw FrameInterrupted(unknownOf: frameBytes, reason: error.reason) }
                throw FrameInterrupted(sent: sent + error.sent, total: frameBytes, reason: error.reason)
            } catch {
                // The first write may have handed bytes to the device before it failed.
                if sent == 0 { throw FrameInterrupted(unknownOf: frameBytes, reason: error) }
                throw FrameInterrupted(sent: sent, total: frameBytes, reason: error)
            }
            if step.pause > .zero { try? await Task.sleep(for: step.pause) }
        }
        return sent
    }

    /// A serial write's deadline: 10 s plus its bytes at the line rate (start, data, parity
    /// and stop bits), so a large definition at a slow rate can finish and drain.
    package static func serialDeadline(bytes: Int, configuration: SerialConfiguration) -> Duration {
        let bits = 1 + configuration.dataBits + (configuration.parity == .none ? 0 : 1) + configuration.stopBits
        let rate = max(1, configuration.baud / bits)
        return .seconds(bytes / rate + 10)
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
