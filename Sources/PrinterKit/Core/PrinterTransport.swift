import Foundation

/// The kind of physical or logical link behind a transport.
public enum TransportKind: String, Sendable, Codable, CaseIterable {
    /// USB printer class.
    case usb
    /// Serial callout.
    case serial
    /// Raw TCP socket.
    case tcp
    /// HID report transport.
    case hid
    /// In-memory test connection.
    case mock
}

/// Identifies the device a transport talks to.
public struct TransportEndpoint: Sendable, Hashable, Codable {
    /// Link kind.
    public var kind: TransportKind
    /// Stable identifier: USB location ID (hex), serial path, `host:port`, …
    public var id: String
    /// Name for menus and status lines.
    public var displayName: String

    /// Construct a stable endpoint identity and a display label.
    public init(kind: TransportKind, id: String, displayName: String) {
        self.kind = kind
        self.id = id
        self.displayName = displayName
    }
}

/// How `write(_:options:)` sends a buffer.
public struct WriteOptions: Sendable {
    /// Split the buffer into chunks of this many bytes. `nil` sends it as one
    /// logical write (still looping over partial writes).
    public var chunkSize: Int?
    /// Pause between chunks. Ignored without `chunkSize`.
    public var interChunkDelay: Duration
    /// Deadline for the whole write, including the delays.
    public var timeout: Duration
    /// Called on the transport's I/O queue after every chunk with
    /// (bytes written so far, total bytes). Keep it cheap and hop to the main
    /// actor yourself before touching UI state.
    public var progress: (@Sendable (Int, Int) -> Void)?
    /// One protocol frame that the printer must receive whole once it started, such as an NV
    /// logo definition. A cancelled task still stops the write before its first byte; after
    /// that the rest is written even if the calling task is cancelled. The deadline and
    /// transport errors still stop it, and a stop after the first byte throws
    /// ``FrameInterrupted`` with the byte count.
    public var frame: Bool

    /// Configure chunking, pacing, total deadline, optional progress reporting and whether
    /// the write is one frame.
    public init(chunkSize: Int? = nil,
                interChunkDelay: Duration = .zero,
                timeout: Duration = .seconds(10),
                progress: (@Sendable (Int, Int) -> Void)? = nil,
                frame: Bool = false) {
        self.chunkSize = chunkSize
        self.interChunkDelay = interChunkDelay
        self.timeout = timeout
        self.progress = progress
        self.frame = frame
    }

    /// One logical write, 10 s deadline.
    public static let `default` = WriteOptions()
}

/// A byte-stream connection to one printer.
///
/// Every concrete transport is an `actor`: one actor instance owns one physical
/// connection and serializes access to it. Blocking system calls run on a
/// private dispatch queue owned by the transport, so callers never block the
/// main actor or the cooperative thread pool.
///
/// Each method call is one atomic operation on the wire: two concurrent
/// `write` calls never interleave their chunks, and `exchange` performs its
/// write and read without another caller getting in between.
///
/// Cancelling the calling `Task` aborts the current operation within roughly
/// 250 ms and throws ``TransportError/cancelled``.
public protocol PrinterTransport: Actor {
    /// What this transport is connected to.
    nonisolated var endpoint: TransportEndpoint { get }
    /// True between a successful `open()` and `close()` (or a disconnect).
    var isOpen: Bool { get }
    /// Opens the connection. Calling it on an open transport does nothing.
    func open() async throws
    /// Closes the connection. Safe to call more than once.
    func close() async
    /// Writes the whole buffer, looping over partial writes. Honors chunking,
    /// inter-chunk delay, the overall deadline and ``WriteOptions/frame`` in `options`.
    func write(_ data: Data, options: WriteOptions) async throws
    /// Reads exactly `count` bytes or throws ``TransportError/timeout(operation:expected:count:transferred:)``
    /// carrying the partial data.
    func read(exactly count: Int, timeout: Duration) async throws -> Data
    /// Waits up to `timeout` for the first byte, then keeps collecting while
    /// more bytes arrive within `interByteGap`, up to `maxCount`. Returns the
    /// collected bytes; an empty `Data` means nothing arrived.
    func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data
    /// Drops bytes the device already sent that nobody has read yet.
    func discardInput() async throws
    /// Discards stale input, writes `request`, then reads exactly
    /// `responseLength` bytes, as one atomic operation. With
    /// `responseLength == 0` it only writes.
    func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data
    /// Attaches a traffic log that receives every byte sent and received.
    func setTrafficLog(_ log: TrafficLog?)
}

extension PrinterTransport {
    /// Writes the whole buffer with ``WriteOptions/default``.
    public func write(_ data: Data) async throws {
        try await write(data, options: .default)
    }

    /// ``read(upTo:timeout:interByteGap:)`` with a 50 ms inter-byte gap.
    public func read(upTo maxCount: Int, timeout: Duration) async throws -> Data {
        try await read(upTo: maxCount, timeout: timeout, interByteGap: .milliseconds(50))
    }
}

extension Duration {
    /// The duration in seconds as a `TimeInterval`.
    public var timeInterval: TimeInterval {
        let c = components
        return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
    }
}

extension PrinterTransport {
    /// Send a fixed number of copies, or repeat until cancellation when count is nil.
    /// The first copy is immediate. Each subsequent delay starts after the previous
    /// write finishes. The payload closure receives a one-based copy number.
    public func sendRepeatedly(count: Int? = nil, interval: Duration = .milliseconds(500),
                               options: WriteOptions = .default,
                               payload: @Sendable (Int) async throws -> Data) async throws {
        guard interval > .zero, count.map({ $0 > 0 }) ?? true else {
            throw TransportError.invalidParameter("Repeat")
        }
        var copy = 1
        while true {
            if Task.isCancelled { throw TransportError.cancelled }
            let data = try await payload(copy)
            try await write(data, options: options)
            if count == copy { return }
            do { try await Task.sleep(for: interval) }
            catch { throw TransportError.cancelled }
            copy += 1
        }
    }
}
