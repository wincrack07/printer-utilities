import XCTest
@testable import PrinterKit

/// A frame reports success only once every byte was written and drained; any failure of a
/// frame is ``FrameInterrupted``, with an unknown delivery when the count cannot be trusted.
/// Fake channels only: no device, no pseudo-terminal.
final class FrameDrainTests: XCTestCase {
    func testAFrameIsDrainedBeforeItSucceedsAndOtherWritesAreNot() async throws {
        let port = DrainPort()
        try await port.open()
        try await port.write(Data([1, 2, 3]), options: .default)
        XCTAssertEqual(port.channel.drains, 0, "a write that is not a frame does not wait for the driver")
        try await port.write(Data([4, 5, 6]), options: WriteOptions(frame: true))
        XCTAssertEqual(port.channel.drains, 1)
        XCTAssertEqual(port.channel.received, Data([1, 2, 3, 4, 5, 6]))
    }

    func testADrainThatDoesNotFinishInterruptsTheFrame() async throws {
        let port = DrainPort()
        try await port.open()
        port.channel.drainFails = true
        do {
            try await port.write(Data(count: 20), options: WriteOptions(frame: true))
            XCTFail("reported as written")
        } catch let frame as FrameInterrupted {
            XCTAssertTrue(frame.deliveryUnknown)
            XCTAssertEqual(frame.total, 20)
        }
        let open = await port.isOpen
        XCTAssertTrue(open, "the fake channel stays usable; a stalled serial channel does not")
    }

    func testAFrameWhoseFirstWriteFailsHasAnUnknownDelivery() async throws {
        let port = DrainPort()
        try await port.open()
        port.channel.firstWriteFails = true
        do {
            try await port.write(Data(count: 15), options: WriteOptions(frame: true))
            XCTFail("reported as written")
        } catch let frame as FrameInterrupted {
            XCTAssertTrue(frame.deliveryUnknown, "0 confirmed does not mean 0 arrived")
        }
    }

    func testAWriteThatIsNotAFrameKeepsItsError() async throws {
        let port = DrainPort()
        try await port.open()
        port.channel.firstWriteFails = true
        do {
            try await port.write(Data(count: 15), options: .default)
            XCTFail("reported as written")
        } catch {
            XCTAssertTrue(error is TransportError)
        }
    }
}

private final class DrainChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _received = Data()
    private var _drains = 0
    private var _drainFails = false
    private var _firstWriteFails = false
    var received: Data { lock.withLock { _received } }
    var drains: Int { lock.withLock { _drains } }
    var drainFails: Bool {
        get { lock.withLock { _drainFails } }
        set { lock.withLock { _drainFails = newValue } }
    }
    var firstWriteFails: Bool {
        get { lock.withLock { _firstWriteFails } }
        set { lock.withLock { _firstWriteFails = newValue } }
    }
    func writeSome(_ p: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        try lock.withLock {
            if _firstWriteFails {
                _firstWriteFails = false
                throw TransportError.timeout(operation: .write, expected: p.count, count: 0, transferred: Data())
            }
            _received.append(contentsOf: p)
            return p.count
        }
    }
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int { 0 }
    func discardInput() {}
    func closeChannel() {}
    func drain(timeout: TimeInterval) throws {
        let fails = lock.withLock { () -> Bool in
            _drains += 1
            return _drainFails
        }
        if fails { throw TransportError.timeout(operation: .write, expected: 0, count: 0, transferred: Data()) }
    }
}

private actor DrainPort: ChannelBackedTransport {
    nonisolated let endpoint = TransportEndpoint(kind: .serial, id: "drain", displayName: "drain")
    let runner = ChannelRunner(label: "DrainPort")
    var log: TrafficLog?
    nonisolated let channel = DrainChannel()
    func open() async throws { try await runner.open { [channel] _ in channel } }
}
