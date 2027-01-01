import XCTest
import PrinterKit

final class TransportTests: XCTestCase {
    func testRepeatedWrites() async throws {
        let mock = MockTransport()
        try await mock.open()
        try await mock.sendRepeatedly(count: 3, interval: .milliseconds(2)) { Data([UInt8($0)]) }
        let writes = await mock.writes
        XCTAssertEqual(writes, [Data([1]), Data([2]), Data([3])])
        let sending = Task {
            try await mock.sendRepeatedly(interval: .seconds(5)) { _ in Data([4]) }
        }
        sending.cancel()
        do { try await sending.value; XCTFail() }
        catch { XCTAssertEqual(error as? TransportError, .cancelled) }
    }

    func testPartialIO() async throws {
        let t = MockTransport(replies: [Data([1,2,3,4])], maxWrite: 2, maxRead: 1)
        try await t.open()
        try await t.open()
        try await t.write(Data([1,2,3,4,5]), options: .init(chunkSize: 3, interChunkDelay: .milliseconds(2)))
        let writes = await t.writes
        XCTAssertEqual(writes, [Data([1,2]),Data([3]),Data([4,5])])
        let exact = try await t.read(exactly: 3, timeout: .seconds(1))
        XCTAssertEqual(exact, Data([1,2,3]))
        let last = try await t.read(upTo: 5, timeout: .seconds(1), interByteGap: .milliseconds(5))
        XCTAssertEqual(last, Data([4]))
        await t.close()
        do { try await t.write(Data([1])); XCTFail() }
        catch { XCTAssertEqual(error as? TransportError, .notOpen) }
    }

    func testDeadlineAndExchange() async throws {
        let t = MockTransport(replies: [Data([9,8])], input: Data([5]))
        try await t.open()
        do {
            _ = try await t.exchange(Data([0]), responseLength: 3, timeout: .milliseconds(25))
            XCTFail()
        } catch {
            XCTAssertEqual(error as? TransportError, .timeout(operation: .read, expected: 3, count: 2, transferred: Data([9,8])))
        }
        let empty = try await t.read(upTo: 2, timeout: .milliseconds(5))
        XCTAssertTrue(empty.isEmpty)
        do {
            try await t.write(Data([1,2]), options: .init(chunkSize: 1, interChunkDelay: .seconds(1), timeout: .milliseconds(15)))
            XCTFail()
        } catch {
            XCTAssertEqual(error as? TransportError, .timeout(operation: .write, expected: 2, count: 1, transferred: Data()))
        }
    }

    func testCancellationAndSerialization() async throws {
        let t = MockTransport(maxWrite: 1)
        try await t.open()
        let read = Task { try await t.read(exactly: 1, timeout: .seconds(5)) }
        try await Task.sleep(for: .milliseconds(10))
        read.cancel()
        do { _ = try await read.value; XCTFail() }
        catch { XCTAssertEqual(error as? TransportError, .cancelled) }
        async let a: Void = t.write(Data([1,2]))
        async let b: Void = t.write(Data([3,4]))
        _ = try await (a,b)
        let fragments = await t.writes
        XCTAssertTrue([[1,2,3,4],[3,4,1,2]].contains(fragments.flatMap(Array.init)))
    }

    /// A frame that started is written to the end even when its task is cancelled; an ordinary
    /// write stops; a task already cancelled starts neither.
    func testAFrameIsNotCutByCancellation() async throws {
        let data = Data((0..<4_000).map { UInt8(truncatingIfNeeded: $0) })
        let framed = MockTransport(maxWrite: 1, holdAfter: 1_000)
        try await framed.open()
        let frame = Task { try await framed.write(data, options: .init(frame: true)) }
        while !framed.holding { try await Task.sleep(for: .milliseconds(2)) }
        frame.cancel()
        framed.releaseHold()
        try await frame.value
        XCTAssertEqual(framed.written, data)

        let plain = MockTransport(maxWrite: 1, holdAfter: 1_000)
        try await plain.open()
        let write = Task { try await plain.write(data) }
        while !plain.holding { try await Task.sleep(for: .milliseconds(2)) }
        write.cancel()
        do { try await write.value; XCTFail() } catch { XCTAssertEqual(error as? TransportError, .cancelled) }
        XCTAssertEqual(plain.bytesWritten, 1_000)

        let late = MockTransport()
        try await late.open()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await late.write(data, options: .init(frame: true))
        }
        do { try await cancelled.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(late.bytesWritten, 0, "nothing of the frame was written")
    }

    /// A frame that fails after its first byte says how many bytes of how many arrived; the
    /// deadline still stops it.
    func testAFrameThatFailsSaysHowManyBytesArrived() async throws {
        let data = Data(repeating: 0x55, count: 500)
        let failing = MockTransport(maxWrite: 7, failAfter: 123)
        try await failing.open()
        do {
            try await failing.write(data, options: .init(frame: true))
            XCTFail()
        } catch let error as FrameInterrupted {
            XCTAssertEqual(error.sent, 123)
            XCTAssertEqual(error.total, 500)
            XCTAssertEqual(error.reason as? TransportError, .disconnected)
        }
        let slow = MockTransport(maxWrite: 1, holdAfter: 10)
        try await slow.open()
        do {
            try await slow.write(data, options: .init(timeout: .milliseconds(100), frame: true))
            XCTFail()
        } catch let error as FrameInterrupted {
            XCTAssertEqual(error.sent, 10)
            XCTAssertEqual((error.reason as? TransportError)?.isTimeout, true)
        }
        slow.releaseHold()
    }

    @MainActor func testTraffic() async throws {
        let log = TrafficLog(capacity: 2)
        let t = MockTransport(replies: [Data([20])])
        await t.setTrafficLog(log)
        try await t.open()
        _ = try await t.exchange(Data([10]), responseLength: 1, timeout: .seconds(1))
        await Task.yield()
        XCTAssertTrue(log.exportText().contains("TX 0A"))
        XCTAssertEqual(log.entries.last?.direction, .received)
        log.append(.info, Data())
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertEqual(log.bytesReceived, 1)
        log.clear()
        XCTAssertEqual(log.bytesSent, 0)
    }
}
