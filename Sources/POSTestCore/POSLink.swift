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
/// decides, when its turn comes, whether it may still be sent.
package struct POSRequest: Sendable {
    /// Where the bytes go. The link opens exactly this target; it never follows a later
    /// selection.
    package let target: POSTarget
    /// Runs once the request's turn in the queue comes, before the held port is reused or a
    /// transport is opened. Throwing refuses the request: nothing is opened or written.
    package let admit: @Sendable () async throws -> Void

    /// A request for `target`, sent only if `admit` returns when its turn comes.
    package init(target: POSTarget, admit: @escaping @Sendable () async throws -> Void) {
        self.target = target
        self.admit = admit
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

    /// Send steps to the request's destination, in order and honouring each pause, once
    /// earlier calls finish. When its turn comes the request's ``POSRequest/admit`` runs
    /// first; if it throws, nothing is opened or written. Returns the number of bytes written.
    @discardableResult
    package func send(_ steps: [POSStep], to request: POSRequest,
                     options: WriteOptions = WriteOptions(timeout: .seconds(30))) async throws -> Int {
        await acquire()
        generation += 1
        defer {
            scheduleIdleClose()
            release()
        }
        try await request.admit()
        return try await write(steps, to: request.target, options: options)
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
