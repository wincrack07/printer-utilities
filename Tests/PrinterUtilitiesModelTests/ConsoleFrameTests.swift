import XCTest
import G80Core
import POSTestCore
@testable import PrinterKit
import PrinterKitUI
@testable import PrinterUtilitiesModel

/// A frame sent from the hex console gets the same size-and-line-rate deadline as a G80 write, is
/// refused before its first byte when it cannot finish within the 30-minute cap, and its failure
/// is explained in words (review of 4070810..93fa277, finding 6).
@MainActor
final class ConsoleFrameTests: XCTestCase {
    private func app(_ port: RatePort) -> AppModel {
        var e = AppEnvironment()
        e.deviceTransports = { _ in port }
        e.defaults = temporaryDefaults()
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        return AppModel(settingsURL: temporarySettingsURL(), environment: e)
    }

    /// A 10 kB NV logo at 9600 baud needs about 11 s at the line rate: it is given that plus 10 s.
    func testAConsoleFrameGetsTheLineRateDeadline() async throws {
        let port = RatePort(), a = app(port)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake"; $0.baudRate = 9600 }
        let bytes = try POSLogo.fsqDownload(MonoBitmap(width: 320, height: 256))[0].data
        await a.connectConsole()
        await a.runConsole(try XCTUnwrap(a.prepareConsoleSend(bytes)))
        XCTAssertEqual(port.channel.written, bytes.count)
        XCTAssertGreaterThanOrEqual(port.channel.drainTimeout, Double(bytes.count / 960 + 9))
        XCTAssertEqual(a.restartNeeded, [])
        await a.disconnectConsole()
        await a.shutdown()
    }

    /// At 1200 baud a write that could not finish in 30 minutes is refused before its first byte.
    func testAConsoleFrameThatCannotFinishIsRefusedBeforeItsFirstByte() async throws {
        let port = RatePort(), a = app(port)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake"; $0.baudRate = 1200 }
        var big = Data([0x1C, 0x71, 1])
        big.append(Data(count: Session.largestWrite(bytesPerSecond: 120)))
        await a.connectConsole()
        await a.runConsole(try XCTUnwrap(a.prepareConsoleSend(big)))
        XCTAssertEqual(port.channel.written, 0)
        XCTAssertEqual(a.restartNeeded, [])
        XCTAssertEqual(a.status, "Too large to send in one transfer")
        _ = await drain(a.log)
        XCTAssertTrue(a.log.entries.contains { $0.note == "Too large to send in one transfer" })
        await a.disconnectConsole()
        await a.shutdown()
    }

    /// An interrupted console frame says what happened, in the bar and the traffic log.
    func testAnInterruptedConsoleFrameIsExplained() async throws {
        let w = Wire(), a = makeApp(w, tool: .g80)
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        w.writeFailure = { _, data in data == G80.clearLogo ? TransportError.disconnected : nil }
        await a.connectConsole()
        await a.runConsole(try XCTUnwrap(a.prepareConsoleSend(G80.clearLogo)))
        _ = await drain(a.log)
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        XCTAssertTrue(a.status.hasPrefix("The transfer of 15 bytes stopped before the printer confirmed it."), a.status)
        let notes = a.log.entries.compactMap(\.note)
        XCTAssertFalse(notes.contains { $0.contains("FrameInterrupted") }, "\(notes)")
        XCTAssertTrue(notes.contains { $0.hasPrefix("The transfer stopped before the printer confirmed every byte.") }, "\(notes)")
        await a.disconnectConsole()
        await a.shutdown()
    }
}

/// A serial channel that accepts every byte and drains only when given at least the bytes' time
/// at 960 bytes a second. No device is opened.
final class RateChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _written = 0
    private var _drainTimeout: TimeInterval = -1
    var written: Int { lock.withLock { _written } }
    var drainTimeout: TimeInterval { lock.withLock { _drainTimeout } }
    func writeSome(_ p: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        lock.withLock { _written += p.count }
        return p.count
    }
    func drain(timeout: TimeInterval) throws {
        let size = lock.withLock { () -> Int in
            _drainTimeout = timeout
            return _written
        }
        if timeout < Double(size) / 960 { throw TransportError.timeout(operation: .write, expected: size, count: 0, transferred: Data()) }
    }
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int { 0 }
    func discardInput() {}
    func closeChannel() {}
}

actor RatePort: ChannelBackedTransport {
    nonisolated let endpoint = TransportEndpoint(kind: .serial, id: "fake", displayName: "fake")
    let runner = ChannelRunner(label: "Rate")
    var log: TrafficLog?
    nonisolated let channel = RateChannel()
    func open() async throws { try await runner.open { [channel] _ in channel } }
}
