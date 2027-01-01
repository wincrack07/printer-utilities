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
