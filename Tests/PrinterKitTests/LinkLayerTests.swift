import Foundation
import IOKit
import XCTest

@testable import PrinterKit

/// Simulated HID device behind the real `HIDChannel` and `HIDInbox`. Output
/// reports are recorded; input reports enter through the same entry point as
/// the IOKit callback, including the leading ID byte of numbered reports.
final class SimulatedHID: @unchecked Sendable {
    let inbox = HIDInbox(64)
    private let lock = NSLock()
    private var sent: [Data] = []
    var reply: (@Sendable (Data, SimulatedHID) -> Void)?

    var outputs: [Data] { lock.withLock { sent } }

    func deliver(_ report: Data, id: UInt32) { inbox.receive(id, report) }
    func unplug() { inbox.receive(0, nil) }

    func transport(reportID: UInt8 = 1, size: Int = 64) -> HIDTransport {
        HIDTransport(name: "SIM") { [self] in
            HIDChannel(inbox: inbox, id: reportID, size: size, maximum: size) { data, _ in
                self.lock.withLock { self.sent.append(data) }
                self.reply?(data, self)
                return kIOReturnSuccess
            }
        }
    }
}

final class HIDReportTests: XCTestCase {
    func testNextInputReportIgnoresTheReportID() async throws {
        let device = SimulatedHID()
        let hid = device.transport()
        try await hid.open()
        device.deliver(Data([2, 1, 0, 0]), id: 2)
        device.deliver(Data([1, 2, 9]), id: 1)
        device.deliver(Data([5, 6]), id: 0)
        let first = try await hid.getNextInputReport(size: 64, timeout: .seconds(1))
        let second = try await hid.getNextInputReport(size: 64, timeout: .seconds(1))
        let third = try await hid.getNextInputReport(size: 64, timeout: .seconds(1))
        XCTAssertEqual(first, Data([1, 0, 0]))
        XCTAssertEqual(second, Data([2, 9]))
        XCTAssertEqual(third, Data([5, 6]))
        await hid.close()
    }

    func testNumberedReadStillMatchesItsID() async throws {
        let device = SimulatedHID()
        let hid = device.transport()
        try await hid.open()
        device.deliver(Data([2, 1]), id: 2)
        do {
            _ = try await hid.getInputReport(id: 1, size: 64, timeout: .milliseconds(60))
            XCTFail("An ID 02 report satisfied an ID 01 read")
        } catch {
            XCTAssertEqual((error as? TransportError).map { if case .timeout = $0 { true } else { false } }, true)
        }
        device.deliver(Data([1, 7]), id: 1)
        let matched = try await hid.getInputReport(id: 1, size: 64, timeout: .seconds(1))
        XCTAssertEqual(matched, Data([7]))
        let leftover = try await hid.getNextInputReport(size: 64, timeout: .seconds(1))
        XCTAssertEqual(leftover, Data([1]))
        await hid.close()
    }

    func testOutputFramingDiscardAndRemoval() async throws {
        let device = SimulatedHID()
        let hid = device.transport()
        try await hid.open()
        try await hid.setOutputReport(Data([3, 4]), id: 1, size: 8, timeout: .seconds(1))
        XCTAssertEqual(device.outputs, [Data([1, 3, 4, 0, 0, 0, 0, 0])])
        device.deliver(Data([2, 1]), id: 2)
        try await hid.discardInput()
        do {
            _ = try await hid.getNextInputReport(size: 64, timeout: .milliseconds(40))
            XCTFail("Discarded report was returned")
        } catch {}
        device.deliver(Data([2, 1, 2]), id: 2)
        do {
            _ = try await hid.getNextInputReport(size: 2, timeout: .seconds(1))
            XCTFail("Oversized report accepted")
        } catch { XCTAssertEqual(error as? TransportError, .invalidParameter("HID input")) }
        device.unplug()
        do {
            _ = try await hid.getNextInputReport(size: 64, timeout: .seconds(1))
            XCTFail("Removal not reported")
        } catch { XCTAssertEqual(error as? TransportError, .disconnected) }
    }
}

final class SerialCloseTests: XCTestCase {
    private func pair() throws -> (master: Int32, slave: Int32) {
        var master: Int32 = 0, slave: Int32 = 0
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { throw TransportError.posix("openpty") }
        return (master, slave)
    }

    /// Collects what the master side reads, slowly, until `count` bytes or end of file.
    private final class Reader: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        private var stall: TimeInterval = 0
        let done = DispatchSemaphore(value: 0)
        var data: Data { lock.withLock { bytes } }
        /// Stop reading once for this long, as a device holding off flow control.
        func pause(_ seconds: TimeInterval) { lock.withLock { stall = seconds } }

        init(_ fd: Int32, count: Int) {
            Thread.detachNewThread { [self] in
                var buffer = [UInt8](repeating: 0, count: 256)
                while data.count < count {
                    let wait = lock.withLock { () -> TimeInterval in
                        defer { stall = 0 }
                        return stall
                    }
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                    let n = read(fd, &buffer, buffer.count)
                    if n <= 0 { break }
                    lock.withLock { bytes.append(contentsOf: buffer[0..<n]) }
                    usleep(5000)
                }
                done.signal()
            }
        }
    }

    /// The far end stops reading for 1.2 s just as the transport closes. A
    /// plain close waits only 0.6 s for a pty, then discards the queued tail.
    func testCloseDeliversTheQueuedTail() async throws {
        let (master, slave) = try pair()
        defer { close(master) }
        let payload = Data((0..<24_576).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
        let reader = Reader(master, count: payload.count)
        let serial = SerialTransport(descriptor: slave, name: "pty")
        try await serial.open()
        try await serial.write(payload, options: .init(timeout: .seconds(20)))
        var queued: Int32 = 0
        XCTAssertEqual(ioctl(slave, TIOCOUTQ, &queued), 0)
        XCTAssertGreaterThan(queued, 0, "The write must leave output queued for close to drain")
        reader.pause(1.2)
        await serial.close()
        XCTAssertEqual(reader.data.count, payload.count, "Close returned before the output drained")
        XCTAssertEqual(reader.done.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(reader.data.suffix(4096), payload.suffix(4096))
        XCTAssertEqual(reader.data, payload)
    }

    func testCloseIsBoundedWhenOutputStalls() async throws {
        let (master, slave) = try pair()
        defer { close(master) }
        let serial = SerialTransport(descriptor: slave, name: "pty", drainLimit: 0.2)
        try await serial.open()
        // Nobody reads the master, as when CTS holds the line.
        try await serial.write(Data(repeating: 0x55, count: 128), options: .init(timeout: .seconds(2)))
        let start = ContinuousClock.now
        await serial.close()
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        let open = await serial.isOpen
        XCTAssertFalse(open)
    }
}

/// Byte channel that replays a bulk pipe's slice results, including slices
/// that time out after moving part of the request.
private final class SlicedPipe: ByteChannel {
    var slices: [Int]
    var received = Data()
    var calls = 0
    init(_ slices: [Int]) { self.slices = slices }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        calls += 1
        let n = min(slices.isEmpty ? 0 : slices.removeFirst(), buffer.count)
        received.append(contentsOf: buffer.prefix(n))
        return n
    }
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int { 0 }
    func discardInput() throws {}
    func closeChannel() {}
}

final class PartialWriteTests: XCTestCase {
    func testTimedOutSlicesResumeAfterTheAcceptedBytes() throws {
        let data = Data(0..<20)
        // 5 bytes moved before a timeout, a slice that moved nothing, then the rest.
        let pipe = SlicedPipe([5, 0, 7, 0, 100])
        final class Progress: @unchecked Sendable { var values: [Int] = [] }
        let progress = Progress()
        try ChannelIO.write(data, to: pipe, options: .init(timeout: .seconds(1), progress: { done, _ in
            progress.values.append(done)
        }), flag: CancellationFlag(), log: nil)
        XCTAssertEqual(pipe.received, data)
        XCTAssertEqual(pipe.calls, 5)
        XCTAssertEqual(progress.values, [20])
    }

    func testDeadlineReportsOnlyAcceptedBytes() {
        let pipe = SlicedPipe([3])
        XCTAssertThrowsError(
            try ChannelIO.write(Data(0..<20), to: pipe, options: .init(timeout: .milliseconds(30)),
                                flag: CancellationFlag(), log: nil)
        ) { error in
            XCTAssertEqual(error as? TransportError,
                           .timeout(operation: .write, expected: 20, count: 3, transferred: Data()))
        }
        XCTAssertEqual(pipe.received, Data(0..<3))
    }
}
