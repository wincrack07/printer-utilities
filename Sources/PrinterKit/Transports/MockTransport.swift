import Foundation

/// Offline byte stream. Each logical write releases the next scripted reply.
/// Initial input is readable immediately. Simulated partial writes are recorded separately.
public actor MockTransport: ChannelBackedTransport {
    /// Stable identifier for an offline connection.
    public nonisolated let endpoint = TransportEndpoint(kind: .mock, id: "mock", displayName: "Mock")
    let runner = ChannelRunner(label: "PrinterKit.Mock")
    var log: TrafficLog?
    private let state: MockChannel

    /// Supply responses in request order and optional limits per system call.
    ///
    /// - Parameters:
    ///   - holdAfter: once this many bytes were accepted, a write waits until
    ///     ``releaseHold()``; a cancelled write stops waiting, and one past its timeout
    ///     accepts nothing, as a real device's does.
    ///   - failAfter: once this many bytes were accepted, the device disconnects.
    public init(replies: [Data] = [], input: Data = Data(), maxWrite: Int = .max, maxRead: Int = .max,
                holdAfter: Int? = nil, failAfter: Int? = nil) {
        state = MockChannel(replies, input, maxWrite, maxRead, holdAfter, failAfter)
    }

    /// Activate the simulated stream without resetting history.
    public func open() async throws {
        let state = self.state
        try await runner.open { _ in state }
    }

    /// Accepted fragments, in wire order, including those from previous sessions.
    public var writes: [Data] { state.writes }
    /// Every byte accepted, in wire order.
    public nonisolated var written: Data { state.written }
    /// Bytes accepted so far.
    public nonisolated var bytesWritten: Int { state.bytesWritten }
    /// True while a write waits at the hold point.
    public nonisolated var holding: Bool { state.holding }
    /// Let writes past the hold point.
    public nonisolated func releaseHold() { state.releaseHold() }
    /// Make bytes available to a pending read.
    public func enqueueInput(_ data: Data) { state.enqueue(data) }
}

private final class MockChannel: ByteChannel, @unchecked Sendable {
    private let condition = NSCondition()
    private var history: [Data] = []
    private var all = Data()
    private var replies: [Data]
    private var input: Data
    private let maxWrite: Int
    private let maxRead: Int
    private let holdAfter: Int?
    private let failAfter: Int?
    private var released = false
    private var waiting = false

    init(_ replies: [Data], _ input: Data, _ maxWrite: Int, _ maxRead: Int, _ holdAfter: Int?, _ failAfter: Int?) {
        self.replies = replies
        self.input = input
        self.maxWrite = max(1, maxWrite)
        self.maxRead = max(1, maxRead)
        self.holdAfter = holdAfter
        self.failAfter = failAfter
    }

    var writes: [Data] {
        condition.lock(); defer { condition.unlock() }
        return history
    }

    var written: Data {
        condition.lock(); defer { condition.unlock() }
        return all
    }

    var bytesWritten: Int {
        condition.lock(); defer { condition.unlock() }
        return all.count
    }

    var holding: Bool {
        condition.lock(); defer { condition.unlock() }
        return waiting
    }

    func releaseHold() {
        condition.lock(); defer { condition.unlock() }
        released = true
        condition.broadcast()
    }

    func enqueue(_ bytes: Data) {
        condition.lock(); defer { condition.unlock() }
        input += bytes
        condition.signal()
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        condition.lock(); defer { condition.unlock() }
        if let failAfter, all.count >= failAfter { throw TransportError.disconnected }
        if let holdAfter, all.count >= holdAfter, !released {
            waiting = true
            defer { waiting = false }
            let end = Date().addingTimeInterval(timeout)
            while !released {
                if flag.isCancelled { throw TransportError.cancelled }
                // Nothing accepted within the timeout, as a stalled device reports.
                if Date() >= end { return 0 }
                condition.wait(until: min(end, Date().addingTimeInterval(0.01)))
            }
        }
        var count = min(buffer.count, maxWrite)
        if let failAfter { count = min(count, failAfter - all.count) }
        if let holdAfter, !released, all.count < holdAfter { count = min(count, holdAfter - all.count) }
        let fragment = Data(buffer.prefix(count))
        history.append(fragment)
        all += fragment
        return fragment.count
    }

    func didWrite() {
        if !replies.isEmpty { enqueue(replies.removeFirst()) }
    }

    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int {
        condition.lock(); defer { condition.unlock() }
        if input.isEmpty { condition.wait(until: Date().addingTimeInterval(timeout)) }
        let n = min(input.count, buffer.count, maxRead)
        input.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: n)
        input.removeFirst(n)
        return n
    }

    func discardInput() {
        condition.lock(); defer { condition.unlock() }
        input.removeAll()
    }

    func closeChannel() { discardInput() }
}
