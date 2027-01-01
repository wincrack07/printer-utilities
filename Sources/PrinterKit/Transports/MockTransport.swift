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
    public init(replies: [Data] = [], input: Data = Data(), maxWrite: Int = .max, maxRead: Int = .max) {
        state = MockChannel(replies, input, maxWrite, maxRead)
    }

    /// Activate the simulated stream without resetting history.
    public func open() async throws {
        let state = self.state
        try await runner.open { _ in state }
    }

    /// Accepted fragments, in wire order, including those from previous sessions.
    public var writes: [Data] { state.writes }
    /// Make bytes available to a pending read.
    public func enqueueInput(_ data: Data) { state.enqueue(data) }
}

private final class MockChannel: ByteChannel, @unchecked Sendable {
    private let condition = NSCondition()
    private var history: [Data] = []
    private var replies: [Data]
    private var input: Data
    private let maxWrite: Int
    private let maxRead: Int

    init(_ replies: [Data], _ input: Data, _ maxWrite: Int, _ maxRead: Int) {
        self.replies = replies
        self.input = input
        self.maxWrite = max(1, maxWrite)
        self.maxRead = max(1, maxRead)
    }

    var writes: [Data] {
        condition.lock(); defer { condition.unlock() }
        return history
    }

    func enqueue(_ bytes: Data) {
        condition.lock(); defer { condition.unlock() }
        input += bytes
        condition.signal()
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        condition.lock(); defer { condition.unlock() }
        let fragment = Data(buffer.prefix(maxWrite))
        history.append(fragment)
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
