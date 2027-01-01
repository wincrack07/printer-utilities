import Foundation

/// Thread-safe cancellation flag shared between a Swift task and blocking I/O
/// running on a dispatch queue.
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }

    func check() throws {
        if isCancelled { throw TransportError.cancelled }
    }
}

/// A synchronous byte channel. Implementations are only ever called from the
/// owning transport's private serial queue, one call at a time.
protocol ByteChannel: AnyObject {
    /// Writes up to `buffer.count` bytes and returns how many were accepted.
    /// Returns 0 when the device did not accept anything within `timeout`.
    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int
    /// Reads up to `buffer.count` bytes. Returns 0 when nothing arrived within
    /// `timeout`.
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int
    /// False after a fatal error or an indeterminate asynchronous write.
    var usable: Bool { get }
    /// A full logical write has completed.
    func didWrite()
    /// Waits until bytes the driver still buffers have left, or throws after `timeout`. A
    /// frame reports success only after this returned.
    func drain(timeout: TimeInterval) throws
    /// Drops pending input.
    func discardInput() throws
    /// Releases the OS resources. Called once.
    func closeChannel()
}

extension ByteChannel {
    var usable: Bool { true }
    func didWrite() {}
    func drain(timeout: TimeInterval) throws {}
}

/// Relative deadlines use the monotonic clock, independent of wall clock changes.
struct Deadline {
    let end: ContinuousClock.Instant
    init(_ seconds: TimeInterval) { end = .now + .seconds(seconds) }
    var remaining: TimeInterval { ContinuousClock.now.duration(to: end).timeInterval }
}

/// Longest single blocking slice, so cancellation is noticed quickly.
let ioSlice: TimeInterval = 0.25

/// The shared write/read algorithms, independent of the physical link.
enum ChannelIO {
    /// Writes all of `data`, honoring chunking, delays and the deadline. A frame is drained
    /// within the same deadline before it returns. A frame that fails in any way throws
    /// ``FrameInterrupted``: with the count when bytes were confirmed, with an unknown delivery
    /// when its first write failed (it may have handed bytes to the device before the failure)
    /// or the drain did not finish.
    static func write(_ data: Data,
                      to channel: ByteChannel,
                      options: WriteOptions,
                      flag: CancellationFlag,
                      log: TrafficLog?) throws {
        let total = data.count
        guard total > 0 else { return }
        let deadline = Deadline(options.timeout.timeInterval)
        let chunk = max(1, options.chunkSize ?? total)
        let delay = options.interChunkDelay.timeInterval
        var offset = 0
        do {
            try write(data, offset: &offset, chunk: chunk, delay: delay, deadline: deadline, to: channel,
                      options: options, flag: flag, log: log)
        } catch {
            guard options.frame else { throw error }
            if offset > 0 { throw FrameInterrupted(sent: offset, total: total, reason: error) }
            throw FrameInterrupted(unknownOf: total, reason: error)
        }
        if options.frame {
            do { try channel.drain(timeout: max(0, deadline.remaining)) } catch {
                throw FrameInterrupted(unknownOf: total, reason: error)
            }
        }
        channel.didWrite()
    }

    private static func write(_ data: Data, offset: inout Int, chunk: Int, delay: TimeInterval, deadline: Deadline,
                              to channel: ByteChannel, options: WriteOptions, flag: CancellationFlag,
                              log: TrafficLog?) throws {
        let total = data.count
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            while offset < total {
                let chunkEnd = offset + min(total - offset, chunk)
                let chunkStart = offset
                do {
                    defer {
                        if offset > chunkStart { log?.record(.sent, Data(raw[chunkStart..<offset])) }
                    }
                    while offset < chunkEnd {
                        try flag.check()
                        let remaining = deadline.remaining
                        if remaining <= 0 {
                            throw TransportError.timeout(operation: .write, expected: total, count: offset, transferred: Data())
                        }
                        let slice = UnsafeRawBufferPointer(rebasing: raw[offset..<chunkEnd])
                        let n: Int
                        do {
                            n = try channel.writeSome(slice, timeout: remaining, flag: flag)
                        } catch TransportError.timeout {
                            throw TransportError.timeout(operation: .write, expected: total, count: offset, transferred: Data())
                        }
                        if n < 0 || n > slice.count {
                            throw TransportError.ioError(code: -1, message: "write returned \(n)")
                        }
                        offset += n
                    }
                }
                options.progress?(offset, total)
                if offset < total && delay > 0 {
                    try sleep(delay, deadline: deadline, flag: flag, written: offset, total: total)
                }
            }
        }
    }

    /// Reads exactly `count` bytes or throws a timeout carrying the partial data.
    static func readExactly(_ count: Int,
                            from channel: ByteChannel,
                            timeout: TimeInterval,
                            flag: CancellationFlag,
                            log: TrafficLog?) throws -> Data {
        guard count > 0 else { return Data() }
        let deadline = Deadline(timeout)
        var buffer = [UInt8](repeating: 0, count: count)
        var got = 0
        defer { if got > 0 { log?.record(.received, Data(buffer[0..<got])) } }
        while got < count {
            try flag.check()
            let remaining = deadline.remaining
            if remaining <= 0 {
                throw TransportError.timeout(operation: .read, expected: count, count: got,
                                             transferred: Data(buffer[0..<got]))
            }
            let n = try buffer.withUnsafeMutableBytes { raw -> Int in
                let slice = UnsafeMutableRawBufferPointer(rebasing: raw[got..<count])
                return try channel.readSome(into: slice, timeout: min(ioSlice, remaining))
            }
            got += n
        }
        return Data(buffer)
    }

    /// Collects bytes: waits up to `timeout` for the first one, then continues
    /// while bytes keep arriving within `gap`, up to `maxCount`.
    static func readUpTo(_ maxCount: Int,
                         from channel: ByteChannel,
                         timeout: TimeInterval,
                         gap: TimeInterval,
                         flag: CancellationFlag,
                         log: TrafficLog?) throws -> Data {
        guard maxCount > 0 else { return Data() }
        let firstDeadline = Deadline(timeout)
        var buffer = [UInt8](repeating: 0, count: maxCount)
        var got = 0
        var gapDeadline: Deadline?
        defer { if got > 0 { log?.record(.received, Data(buffer[0..<got])) } }
        while got < maxCount {
            try flag.check()
            let limit: Deadline
            if let last = gapDeadline {
                limit = last
            } else {
                limit = firstDeadline
            }
            let remaining = limit.remaining
            if remaining <= 0 { break }
            let n: Int
            do {
                n = try buffer.withUnsafeMutableBytes { raw -> Int in
                    let slice = UnsafeMutableRawBufferPointer(rebasing: raw[got..<maxCount])
                    return try channel.readSome(into: slice, timeout: min(ioSlice, remaining))
                }
            } catch TransportError.disconnected where got > 0 {
                break
            }
            if n > 0 {
                got += n
                gapDeadline = Deadline(gap)
            }
        }
        return Data(buffer[0..<got])
    }

    private static func sleep(_ seconds: TimeInterval, deadline: Deadline, flag: CancellationFlag,
                              written: Int, total: Int) throws {
        let end = Deadline(seconds)
        while true {
            try flag.check()
            let left = end.remaining
            if left <= 0 { return }
            if deadline.remaining <= 0 {
                throw TransportError.timeout(operation: .write, expected: total, count: written, transferred: Data())
            }
            Thread.sleep(forTimeInterval: max(0, min(left, 0.05, deadline.remaining)))
        }
    }
}

/// Runs blocking channel operations on a private serial queue and bridges them
/// to async/await with cancellation.
final class ChannelRunner: @unchecked Sendable {
    let queue: DispatchQueue
    private let lock = NSLock()
    private var channel: ByteChannel?

    init(label: String) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    var isAttached: Bool {
        lock.lock(); defer { lock.unlock() }
        return channel != nil
    }

    /// Runs `body` on the queue (used for open, which has no channel yet).
    func runDetached<T: Sendable>(_ body: @escaping @Sendable (CancellationFlag) throws -> T) async throws -> T {
        let flag = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
                queue.async {
                    do {
                        try flag.check()
                        cont.resume(returning: try body(flag))
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    deinit {
        if let channel {
            let box = UncheckedBox(channel)
            queue.async { box.value.closeChannel() }
        }
    }

    func open(_ make: @escaping @Sendable (CancellationFlag) throws -> ByteChannel) async throws {
        try await runDetached { [self] flag in
            guard !isAttached else { return }
            let channel = try make(flag)
            if flag.isCancelled {
                channel.closeChannel()
                throw TransportError.cancelled
            }
            attach(channel)
        }
    }

    private func attach(_ channel: ByteChannel) {
        lock.lock(); self.channel = channel; lock.unlock()
    }

    /// Runs `body` against the attached channel on the queue. A `shielded` body is not
    /// stopped by the task's cancellation once it started (a frame); a task already
    /// cancelled does not start it.
    func run<T: Sendable>(shielded: Bool = false,
                          _ body: @escaping (ByteChannel, CancellationFlag) throws -> T) async throws -> T {
        let flag = CancellationFlag()
        let box = UncheckedBox(body)
        if shielded {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
                enqueue(box, flag: flag, cont)
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
                enqueue(box, flag: flag, cont)
            }
        } onCancel: {
            flag.cancel()
        }
    }

    private func enqueue<T: Sendable>(_ box: UncheckedBox<(ByteChannel, CancellationFlag) throws -> T>,
                                      flag: CancellationFlag, _ cont: CheckedContinuation<T, Error>) {
        queue.async { [self] in
            lock.lock(); let ch = channel; lock.unlock()
            guard let ch else {
                cont.resume(throwing: TransportError.notOpen)
                return
            }
            do {
                try flag.check()
                let value = try box.value(ch, flag)
                if !ch.usable { self.detachAndClose(ch) }
                cont.resume(returning: value)
            } catch let error as TransportError {
                if error == .disconnected || !ch.usable { self.detachAndClose(ch) }
                cont.resume(throwing: error)
            } catch let error as FrameInterrupted {
                if error.reason as? TransportError == .disconnected || !ch.usable { self.detachAndClose(ch) }
                cont.resume(throwing: error)
            } catch {
                cont.resume(throwing: error)
            }
        }
    }

    /// Closes the channel on the queue, after any running operation.
    func close() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                lock.lock(); let ch = channel; channel = nil; lock.unlock()
                ch?.closeChannel()
                cont.resume()
            }
        }
    }

    private func detachAndClose(_ ch: ByteChannel) {
        lock.lock()
        if channel === ch { channel = nil } else { lock.unlock(); return }
        lock.unlock()
        ch.closeChannel()
    }
}

/// Wraps a non-Sendable value whose access is confined to one queue.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Shared implementation for transports built on a ``ByteChannel``.
protocol ChannelBackedTransport: PrinterTransport {
    var runner: ChannelRunner { get }
    var log: TrafficLog? { get set }
}

extension ChannelBackedTransport {
    /// Whether the connection currently owns a channel.
    public var isOpen: Bool { runner.isAttached }

    /// Close after previously queued operations complete.
    public func close() async {
        await runner.close()
    }

    /// Write all chunks atomically with respect to other calls. A frame is not stopped by
    /// the task's cancellation once it started.
    public func write(_ data: Data, options: WriteOptions) async throws {
        let log = self.log
        try await runner.run(shielded: options.frame) { ch, flag in
            try ChannelIO.write(data, to: ch, options: options, flag: flag, log: log)
        }
    }

    /// Read exactly the requested length or throw with the partial payload.
    public func read(exactly count: Int, timeout: Duration) async throws -> Data {
        let log = self.log
        return try await runner.run { ch, flag in
            try ChannelIO.readExactly(count, from: ch, timeout: timeout.timeInterval, flag: flag, log: log)
        }
    }

    /// Wait for the first byte, then finish after the specified quiet interval.
    public func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data {
        let log = self.log
        return try await runner.run { ch, flag in
            try ChannelIO.readUpTo(maxCount, from: ch, timeout: timeout.timeInterval,
                                   gap: interByteGap.timeInterval, flag: flag, log: log)
        }
    }

    /// Drop unread input already buffered by the channel.
    public func discardInput() async throws {
        try await runner.run { ch, _ in try ch.discardInput() }
    }

    /// Discard stale input, send and receive under one shared deadline.
    public func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data {
        let log = self.log
        return try await runner.run { ch, flag in
            guard responseLength >= 0 else { throw TransportError.invalidParameter("responseLength") }
            let deadline = Deadline(timeout.timeInterval)
            if responseLength > 0 { try ch.discardInput() }
            let options = WriteOptions(timeout: .seconds(deadline.remaining))
            try ChannelIO.write(request, to: ch, options: options, flag: flag, log: log)
            return try ChannelIO.readExactly(responseLength, from: ch, timeout: deadline.remaining, flag: flag, log: log)
        }
    }

    /// Set the destination for subsequent traffic or pass nil to stop logging.
    public func setTrafficLog(_ log: TrafficLog?) {
        self.log = log
    }
}

/// Single completion delivered from an OS callback to a channel's worker queue.
final class IOCompletion<Value>: @unchecked Sendable {
    private let signal = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Value?

    func finish(_ value: Value) {
        lock.lock(); defer { lock.unlock() }
        guard result == nil else { return }
        result = .some(value)
        signal.signal()
    }

    func poll(_ timeout: TimeInterval) -> Value? {
        guard signal.wait(timeout: .now() + timeout) == .success else { return nil }
        return result
    }

    func wait(_ deadline: Deadline, _ flag: CancellationFlag, _ timeout: TransportError) throws -> Value {
        while true {
            try flag.check()
            let remaining = deadline.remaining
            guard remaining > 0 else { throw timeout }
            if signal.wait(timeout: .now() + min(ioSlice, remaining)) == .success { return result! }
        }
    }
}
