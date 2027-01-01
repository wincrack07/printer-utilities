import Foundation
import IOKit.serial

/// An IOKit serial callout service. Enumeration never opens the device.
public struct SerialDevice: Sendable, Hashable, Identifiable {
    /// Callout node, for example /dev/cu.usbserial-1234.
    public let path: String
    /// USB vendor ID, if applicable.
    public let vendorID: UInt16?
    /// USB product ID, if applicable.
    public let productID: UInt16?
    /// The callout path is the picker identity.
    public var id: String { path }
}

/// UART options, defaulting to 115200 8N1 without handshaking.
public struct SerialConfiguration: Sendable, Equatable {
    /// Parity bit generation and checking.
    public enum Parity: Sendable, CaseIterable {
        /// Disable parity.
        case none
        /// Even parity.
        case even
        /// Odd parity.
        case odd
    }
    /// Hardware, software or combined handshaking.
    public enum Flow: Sendable, CaseIterable {
        /// Disable handshaking.
        case none
        /// RTS and CTS lines.
        case rtsCTS
        /// Software start and stop characters.
        case xonXoff
        /// DTR and DSR lines.
        case dtrDSR
        /// RTS/CTS plus software flow control.
        case rtsCTSAndXonXoff
    }
    /// Bits per second, subject to driver support.
    public var baud: Int
    /// Number of data bits, 5…8.
    public var dataBits: Int
    /// UART parity.
    public var parity: Parity
    /// Number of stop bits, 1 or 2.
    public var stopBits: Int
    /// UART flow control.
    public var flow: Flow
    /// Optional initial DTR level.
    public var dtr: Bool?
    /// Optional initial RTS level.
    public var rts: Bool?

    /// Set initial line levels only when supported by the adapter.
    public init(baud: Int = 115200, dataBits: Int = 8, parity: Parity = .none,
                stopBits: Int = 1, flow: Flow = .none, dtr: Bool? = nil, rts: Bool? = nil) {
        self.baud = baud
        self.dataBits = dataBits
        self.parity = parity
        self.stopBits = stopBits
        self.flow = flow
        self.dtr = dtr
        self.rts = rts
    }
}

/// Nonblocking Darwin serial connection with termios and IOSSIOSPEED.
public actor SerialTransport: ChannelBackedTransport {
    /// Callout path and display name.
    public nonisolated let endpoint: TransportEndpoint
    /// Settings applied at open.
    public nonisolated let configuration: SerialConfiguration
    let runner = ChannelRunner(label: "PrinterKit.Serial")
    var log: TrafficLog?
    private let make: @Sendable () throws -> SerialChannel

    /// Select a /dev/cu.* callout node.
    public init(path: String, configuration: SerialConfiguration = .init()) {
        self.init(name: path, configuration: configuration) { try SerialChannel(path, configuration) }
    }

    /// Adopt an already open terminal descriptor, such as one side of a
    /// pseudo-terminal in tests. The transport closes it.
    init(descriptor: Int32, name: String, configuration: SerialConfiguration = .init(),
         drainLimit: TimeInterval? = nil) {
        self.init(name: name, configuration: configuration) {
            try SerialChannel(descriptor: descriptor, name: name, configuration, drainLimit: drainLimit)
        }
    }

    private init(name: String, configuration: SerialConfiguration,
                 make: @escaping @Sendable () throws -> SerialChannel) {
        endpoint = TransportEndpoint(kind: .serial, id: name, displayName: name)
        self.configuration = configuration
        self.make = make
    }

    /// Enumerate callout services and their USB parent identifiers.
    public static func discover() async throws -> [SerialDevice] {
        var devices: [SerialDevice] = []
        try Registry.visit(kIOSerialBSDServiceValue) { service in
            if let path: String = Registry.property(service, kIOCalloutDeviceKey), path.hasPrefix("/dev/cu.") {
                devices.append(SerialDevice(path: path, vendorID: Registry.number(service, "idVendor")?.uint16Value,
                                            productID: Registry.number(service, "idProduct")?.uint16Value))
            }
            return false
        }
        return devices.sorted { $0.path < $1.path }
    }

    /// Open exclusively, apply settings and flush both queues.
    public func open() async throws {
        let make = self.make
        try await runner.open { _ in try make() }
    }

    /// Set one or both modem lines. Nil leaves a line unchanged.
    public func setLines(dtr: Bool? = nil, rts: Bool? = nil) async throws {
        try await runner.run { channel, _ in try (channel as! SerialChannel).lines(dtr, rts) }
    }

    /// Discard queued input, queued output or both.
    public func flush(input: Bool = true, output: Bool = true) async throws {
        try await runner.run { channel, _ in try (channel as! SerialChannel).flush(input, output) }
    }
}

/// The calls a serial channel makes to drain and close its descriptor. Tests substitute fakes:
/// no device or pseudo-terminal is opened.
struct SerialSystem: Sendable {
    /// `tcdrain`: 0, or the errno it failed with.
    var drain: @Sendable (Int32) -> Int32
    /// `tcflush(TCOFLUSH)`: discard queued output, which releases a blocked `tcdrain`.
    var discardOutput: @Sendable (Int32) -> Void
    /// Restore the original settings (after the output drained, or at once) and close.
    var restoreAndClose: @Sendable (Int32, termios, _ drained: Bool) -> Void

    static let live = SerialSystem(
        drain: { fd in tcdrain(fd) == 0 ? 0 : errno },
        discardOutput: { fd in tcflush(fd, TCOFLUSH) },
        restoreAndClose: { fd, original, drained in
            var settings = original
            tcsetattr(fd, drained ? TCSADRAIN : TCSANOW, &settings)
            Darwin.close(fd)
        })
}

final class SerialChannel: ByteChannel {
    let fd: Int32
    var original = termios()
    /// Longest wait at close for output still queued in the driver.
    let drainLimit: TimeInterval
    private let system: SerialSystem

    /// A channel over no device, for tests of the drain and close: every call goes to `system`.
    init(testing system: SerialSystem, drainLimit: TimeInterval) {
        fd = -1
        self.drainLimit = drainLimit
        self.system = system
    }

    convenience init(_ path: String, _ config: SerialConfiguration) throws {
        guard path.hasPrefix("/dev/cu."), !path.dropFirst(5).contains("/"), !path.utf8.contains(0),
              Self.valid(config) else { throw TransportError.invalidParameter(path) }
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw TransportError.posix(path) }
        try self.init(descriptor: fd, name: path, config)
    }

    /// Take ownership of `fd`, closing it on failure.
    init(descriptor fd: Int32, name: String, _ config: SerialConfiguration, drainLimit: TimeInterval? = nil) throws {
        self.fd = fd
        system = .live
        // Allow for 16 KiB of driver and adapter buffering at the line rate.
        self.drainLimit = drainLimit ?? min(30, 2 + 16384 * 10 / Double(max(config.baud, 1)))
        guard Self.valid(config) else {
            Darwin.close(fd)
            throw TransportError.invalidParameter(name)
        }
        guard ioctl(fd, TIOCEXCL) == 0, tcgetattr(fd, &original) == 0 else {
            let error = TransportError.posix(name)
            Darwin.close(fd)
            throw error
        }
        do {
            var attr = original
            cfmakeraw(&attr)
            attr.c_cflag = tcflag_t(CREAD | CLOCAL) | [CS5, CS6, CS7, CS8].map(tcflag_t.init)[config.dataBits - 5]
            attr.c_iflag = 0
            if config.stopBits == 2 { attr.c_cflag |= tcflag_t(CSTOPB) }
            if config.parity != .none {
                attr.c_iflag |= tcflag_t(INPCK)
                attr.c_cflag |= tcflag_t(PARENB)
                if config.parity == .odd { attr.c_cflag |= tcflag_t(PARODD) }
            }
            if config.flow == .rtsCTS || config.flow == .rtsCTSAndXonXoff { attr.c_cflag |= tcflag_t(CRTSCTS) }
            if config.flow == .dtrDSR { attr.c_cflag |= tcflag_t(CDTR_IFLOW | CDSR_OFLOW) }
            if config.flow == .xonXoff || config.flow == .rtsCTSAndXonXoff {
                attr.c_iflag |= tcflag_t(IXON | IXOFF)
                withUnsafeMutableBytes(of: &attr.c_cc) {
                    $0[Int(VSTART)] = 17
                    $0[Int(VSTOP)] = 19
                }
            }
            let standard = [300,600,1200,2400,4800,9600,19200,38400,57600,115200,230400].contains(config.baud)
            var speed = speed_t(config.baud)
            guard cfsetspeed(&attr, standard ? speed : 9600) == 0, tcsetattr(fd, TCSANOW, &attr) == 0 else {
                throw TransportError.posix("termios")
            }
            // _IOW('T', 2, speed_t) in IOKit/serial/ioss.h is a C-only macro.
            let iossiospeed = UInt(0x80005402) | (UInt(MemoryLayout<speed_t>.size) << 16)
            if !standard && ioctl(fd, iossiospeed, &speed) != 0 { throw TransportError.posix("IOSSIOSPEED") }
            try lines(config.dtr, config.rts)
            try flush(true, true)
        } catch {
            closeChannel()
            throw error
        }
    }


    private static func valid(_ config: SerialConfiguration) -> Bool {
        (1...Int(UInt32.max)).contains(config.baud) && (5...8).contains(config.dataBits)
            && (1...2).contains(config.stopBits)
    }

    func lines(_ dtr: Bool?, _ rts: Bool?) throws {
        for (level, mask) in [(dtr, TIOCM_DTR), (rts, TIOCM_RTS)] {
            guard let level else { continue }
            var bits = Int32(mask)
            guard ioctl(fd, level ? TIOCMBIS : TIOCMBIC, &bits) == 0 else { throw TransportError.posix("DTR/RTS") }
        }
    }

    func flush(_ input: Bool, _ output: Bool) throws {
        guard input || output else { return }
        guard tcflush(fd, input && output ? TCIOFLUSH : input ? TCIFLUSH : TCOFLUSH) == 0 else {
            throw TransportError.posix("tcflush")
        }
    }

    func discardInput() throws { try flush(true, false) }

    /// Set once a drain did not finish: the channel is closed instead of reused.
    private var stalled = false
    var usable: Bool { !stalled }

    /// The one owner of the descriptor's `tcdrain` and of its close: at most one helper thread
    /// runs `tcdrain` at a time, a drain that timed out leaves its helper here for the close to
    /// reuse, and the descriptor is closed by the last helper, never under a blocked call.
    private let owner = DrainOwner()

    private final class DrainOwner: @unchecked Sendable {
        let lock = NSLock()
        /// The helper running `tcdrain` now, if any.
        var helper: Helper?
        /// The close was asked for: the helper running (or started for it) closes when it ends.
        var closeRequested = false
        var closed = false
        /// The queued output was discarded to release a stalled `tcdrain`.
        var discarded = false
    }

    /// One `tcdrain` on a helper thread. `done` is left when it returned.
    private final class Helper: @unchecked Sendable {
        let done = DispatchGroup()
        var code: Int32 = 0
    }

    /// The running helper, or a new one. Call with the owner's lock held.
    private func helperLocked() -> Helper {
        if let helper = owner.helper { return helper }
        let helper = Helper()
        helper.done.enter()
        owner.helper = helper
        let (fd, original, system, owner) = (self.fd, self.original, self.system, self.owner)
        let thread = Thread {
            var code: Int32
            repeat { code = system.drain(fd) } while code == EINTR
            let (close, drained) = owner.lock.withLock { () -> (Bool, Bool) in
                helper.code = code
                owner.helper = nil
                let close = owner.closeRequested && !owner.closed
                if close { owner.closed = true }
                return (close, code == 0 && !owner.discarded)
            }
            if close { system.restoreAndClose(fd, original, drained) }
            helper.done.leave()
        }
        thread.name = "PrinterKit.Serial.drain"
        thread.start()
        return helper
    }

    /// Wait for output still queued in the driver, up to `timeout`. tcdrain has no timeout, so
    /// a helper thread runs it; if it does not return in time the channel becomes unusable, the
    /// helper stays with the channel's owner, and the close (``closeChannel()``) waits for that
    /// same helper, then discards the stalled output, which releases it.
    func drain(timeout: TimeInterval) throws {
        let helper = owner.lock.withLock { helperLocked() }
        guard helper.done.wait(timeout: .now() + max(0, timeout)) == .success else {
            stalled = true
            throw TransportError.timeout(operation: .write, expected: 0, count: 0, transferred: Data())
        }
        if helper.code != 0 {
            stalled = true
            throw TransportError.posix("tcdrain", helper.code)
        }
    }

    /// Closing a nonblocking terminal discards its queued output, so drain it first. tcdrain has
    /// no timeout and blocks while CTS holds output back, so the helper drains (the one a
    /// timed-out drain left, or a new one), then restores the settings and closes. After
    /// `drainLimit` the stalled output is discarded, which releases the helper.
    func closeChannel() {
        let helper = owner.lock.withLock { () -> Helper? in
            guard !owner.closeRequested else { return nil }
            owner.closeRequested = true
            return helperLocked()
        }
        guard let helper, helper.done.wait(timeout: .now() + drainLimit) == .timedOut else { return }
        owner.lock.withLock {
            guard !owner.closed else { return }
            owner.discarded = true
            system.discardOutput(fd)
        }
        _ = helper.done.wait(timeout: .now() + 1)
    }

    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int {
        guard try waitForFD(fd, events: POLLIN, timeout: timeout) else { return 0 }
        let n = Darwin.read(fd, buffer.baseAddress, buffer.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return 0 }
        if n < 0 { throw TransportError.posix("read") }
        guard n > 0 else { throw TransportError.disconnected }
        return n
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        guard try waitForFD(fd, events: POLLOUT, timeout: min(ioSlice, timeout)) else { return 0 }
        let n = Darwin.write(fd, buffer.baseAddress, buffer.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return 0 }
        if n < 0 { throw TransportError.posix("write") }
        return n
    }
}
