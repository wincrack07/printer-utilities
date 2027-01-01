import XCTest
import G80Core
import POSTestCore
@testable import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// A frame that ended without every byte confirmed quarantines the physical endpoint it went
/// to: `admit` refuses every write there, from every path, and everything prepared before stays
/// refused after the restart is acknowledged (review of 4d31e6e..4070810).
@MainActor
final class QuarantineTests: XCTestCase {
    private let timeout = TransportError.timeout(operation: .write, expected: 15, count: 3, transferred: Data())

    // MARK: 1. The console

    /// The console's writes are checked against the physical printer it is pinned to, not its
    /// connection ID.
    func testAConsoleWriteAfterAnInterruptedConsoleFrameIsRefused() async throws {
        let w = Wire(), a = makeApp(w, tool: .g80)
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        let cut = timeout
        w.writeFailure = { _, data in
            data == G80.clearLogo ? FrameInterrupted(sent: 3, total: data.count, reason: cut) : nil
        }
        await a.connectConsole()
        await a.runConsole(try XCTUnwrap(a.prepareConsoleSend(G80.clearLogo)))
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        if let next = a.prepareConsoleSend(Data([42])) { await a.runConsole(next) }
        XCTAssertEqual(w.writes, [], "nothing more reaches the printer through the console")
        XCTAssertEqual(a.status, "The last transfer to this printer stopped partway. Switch it off and on first.")
        await a.disconnectConsole()
    }

    // MARK: 2. A first write whose delivery is unknown

    /// A first chunk submitted, its completion lost: the frame counts as interrupted with an
    /// unknown delivery, and the send queued behind it is refused.
    func testAnUncertainFirstWriteQuarantines() async throws {
        let port = LostCompletionPort()
        var e = AppEnvironment()
        e.posTransports = { _ in port }
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        e.defaults = temporaryDefaults()
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        let frame = Task { await a.pos.send(G80.clearLogo) }
        guard await eventually(.seconds(3), { port.pipe.barrier.entered }) else { port.pipe.barrier.release(); return XCTFail() }
        let next = Task { await a.pos.send(Data([42])) }
        guard await eventually(.seconds(3), { a.pos.pendingWork == 2 }) else { port.pipe.barrier.release(); return XCTFail() }
        port.pipe.barrier.release()
        let ok = await frame.value, sent = await next.value
        XCTAssertFalse(ok)
        XCTAssertFalse(sent, "the queued send is refused")
        XCTAssertEqual(port.pipe.received, Data(G80.clearLogo.prefix(3)), "only the prefix of the first chunk")
        XCTAssertEqual(a.restartNeeded, ["127.0.0.1:9100"])
        await a.shutdown()
    }

    /// The message says the delivery is unknown instead of “0 of 15 bytes”.
    func testAnUncertainFrameSaysTheDeliveryIsUnknown() {
        let frame = FrameInterrupted(unknownOf: 15, reason: TransportError.disconnected)
        XCTAssertEqual(POSAppModel.message(for: frame),
                       "The transfer of 15 bytes stopped before the printer confirmed it. The printer may be waiting "
                       + "for the rest: switch it off and on before using it. The printer was disconnected.")
    }

    // MARK: 3. Serial drain

    /// A serial frame succeeds only once the driver drained it; a drain that does not finish in
    /// the frame's deadline is an interrupted frame, reported and quarantined.
    func testASerialFrameThatDoesNotDrainIsInterrupted() async throws {
        let port = FakeSerialPort()
        var e = AppEnvironment()
        e.posTransports = { _ in port }
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        e.defaults = temporaryDefaults()
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake" }
        port.channel.drainFails = true
        let ok = await a.pos.send(G80.clearLogo)
        XCTAssertFalse(ok, "never reported as success")
        XCTAssertEqual(port.channel.drains, 1)
        XCTAssertEqual(a.restartNeeded, ["fake"])
        XCTAssertTrue(a.pos.status.hasPrefix("The transfer of 15 bytes stopped before the printer confirmed it."), a.pos.status)
        await a.shutdown()
    }

    /// A drained serial frame succeeds; a write that is not a frame does not wait for a drain.
    func testADrainedSerialFrameSucceeds() async throws {
        let port = FakeSerialPort()
        var e = AppEnvironment()
        e.posTransports = { _ in port }
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        e.defaults = temporaryDefaults()
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake" }
        let plain = await a.pos.send(Data([0x1B, 0x40]))
        XCTAssertTrue(plain)
        XCTAssertEqual(port.channel.drains, 0)
        let ok = await a.pos.send(G80.clearLogo)
        XCTAssertTrue(ok)
        XCTAssertEqual(port.channel.drains, 1)
        XCTAssertEqual(a.restartNeeded, [])
        await a.shutdown()
    }

    // MARK: 4. Acknowledging one printer

    func testAcknowledgingOnePrinterLeavesAnotherBlocked() async throws {
        let w = Wire(), a = makeApp(w)
        a.detect.apply([printerA, printerB])
        a.selectUSB(printerA.id)
        a.dispatch.frameInterrupted(.usb(printerA))
        a.selectUSB(printerB.id)
        a.dispatch.frameInterrupted(.usb(printerB))
        XCTAssertEqual(a.quarantined.map(\.id), ["01100000", "01200000"])
        XCTAssertEqual(a.quarantined.map(\.name), ["POS-80 A · USB 01100000", "POS-80 B · USB 01200000"])
        a.acknowledgeRestart()
        XCTAssertEqual(a.restartNeeded, ["01100000"], "only the printer the bar selects")
        a.selectUSB(printerA.id)
        let ok = await a.pos.send(Data([42]))
        XCTAssertFalse(ok)
        a.acknowledgeRestart("01100000")
        XCTAssertEqual(a.restartNeeded, [])
        let after = await a.pos.send(Data([43]))
        XCTAssertTrue(after)
        XCTAssertEqual(w.writes, ["usb 01100000/0#11 2B"])
        await a.shutdown()
    }

    // MARK: 5. Old work stays stopped

    /// AutoSend asleep between ticks when a frame fails: acknowledging before its next tick does
    /// not revive it.
    func testAutoSendDoesNotResumeAfterTheRestartIsAcknowledged() async throws {
        let w = Wire(), a = makeApp(w)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1"; $0.cycle = 500 }
        a.pos.currentTab.text = "X"
        a.pos.setAutoSend(true)
        guard await eventually(.seconds(3), { a.pos.autoSendProgress.count == 1 }) else { return XCTFail() }
        w.openHook = { _ in if w.posTargets.count == 3 { throw TransportError.disconnected } }
        let ok = await a.pos.send(try POSLogo.fsqMultiDownload([MonoBitmap(width: 8, height: 8)]))
        XCTAssertFalse(ok)
        XCTAssertEqual(a.restartNeeded, ["127.0.0.1:9100"])
        a.acknowledgeRestart()
        let before = w.writes.count
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertFalse(a.pos.autoSending)
        XCTAssertEqual(w.writes.count, before, "\(w.writes)")
        XCTAssertEqual(a.pos.status,
                       "AutoSend stopped. Sends completed: 1. The printer was restarted after this was started. Start it again.")
        await a.shutdown()
    }

    /// An operation prepared before the quarantine is refused after the acknowledgement; one
    /// prepared after it is sent.
    func testWorkPreparedBeforeTheQuarantineStaysRefused() async throws {
        let w = Wire(), a = makeApp(w)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        let old = try XCTUnwrap(a.pos.prepare([POSStep(Data([41]))]))
        a.dispatch.frameInterrupted(.tcp(host: "127.0.0.1", port: 9100, connectTimeout: nil))
        a.acknowledgeRestart("127.0.0.1:9100")
        let stale = await a.pos.run(old)
        XCTAssertFalse(stale)
        XCTAssertEqual(a.pos.status, "The printer was restarted after this was started. Start it again.")
        let fresh = await a.pos.send(Data([42]))
        XCTAssertTrue(fresh)
        XCTAssertEqual(w.writes, ["net 127.0.0.1:9100 2A"])
        await a.shutdown()
    }

    /// Every path that writes to the quarantined printer is refused, and the other printer is not.
    func testEveryWritePathRefusesAQuarantinedPrinter() async throws {
        let w = Wire(), spooler = FakeSpooler(queues: ["Office"]), a = makeApp(w, tool: .g80, spooler: spooler)
        w.respond = { $0 == G80.live ? Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F]) : nil }
        a.detect.apply([printerA, printerB])
        a.selectUSB(printerA.id)
        a.dispatch.frameInterrupted(.usb(printerA))
        let pos = await a.pos.send(Data([1]))
        XCTAssertFalse(pos, "POS")
        a.g80.submit(.send([G80.cut]))
        let g80Done = await eventually { !a.g80.busy }
        XCTAssertTrue(g80Done)
        XCTAssertEqual(a.g80.alert, "The last transfer to this printer stopped partway. Switch it off and on first.")
        await a.connectConsole()
        XCTAssertNil(a.connection.transport, "console")
        a.g80.toggleTimer(send: false)
        let monitorStopped = await eventually { !a.g80.timing }
        XCTAssertTrue(monitorStopped, "monitor")
        a.updateSettings { $0.driverQueue = "Office" }
        await a.pos.driverPrint()
        XCTAssertTrue(spooler.jobs.isEmpty, "Driver Print cannot tell which device its queue drives")
        XCTAssertEqual(w.writes, [])
        a.selectUSB(printerB.id)
        let other = await a.pos.send(Data([2]))
        XCTAssertFalse(other, "no printer while one is quarantined: a USB printer and an address may be one machine")
        XCTAssertEqual(a.pos.status, "POS-80 A · USB 01100000 needs a restart first. Nothing was sent.")
        XCTAssertEqual(w.writes, [])
        a.acknowledgeRestart("01100000")
        let after = await a.pos.send(Data([2]))
        XCTAssertTrue(after, "another printer once the restart was acknowledged")
        XCTAssertEqual(w.writes, ["usb 01200000/0#12 02"])
        await a.shutdown()
    }

    /// A firmware transfer that fails after its first HID write quarantines its USB location.
    func testAFirmwareTransferThatFailsMidwayIsQuarantined() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .g80)
        let bootloader = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: 0x0130_0000, product: "GD32 IAP",
                                    usagePage: nil, usage: nil, inputSize: 65, outputSize: 65, registryEntryID: 77)
        app.dispatch.hidDiscover = { [bootloader] }
        app.dispatch.hidTransport = { (_: HIDPrinter) in FakeTransport(label: "hid", wire: wire) }
        app.showG80Tab(4)
        let firmware = try Firmware(binary: Data(repeating: 0xAA, count: 62 * 4))
        let blocks = Array(firmware.blocks())
        wire.respond = { data in
            if data == Data([1]) { return Data([0]) }
            if data == firmware.erase { return Data([1]) }
            return nil
        }
        wire.writeFailure = { _, data in data == blocks[1] ? TransportError.disconnected : nil }
        XCTAssertTrue(app.g80.flash(firmware, to: bootloader))
        let done = await eventually { !app.g80.flashing }
        XCTAssertTrue(done)
        XCTAssertEqual(app.restartNeeded, ["01300000"])
        XCTAssertEqual(app.quarantined.map(\.name), ["GD32 IAP · USB 01300000"])
    }

    // MARK: Replaced devices

    /// A different device at the quarantined USB location (another serial number) clears it;
    /// the same printer attached again does not, and work prepared before stays refused.
    func testOnlyAProvenDifferentDeviceClearsAUSBQuarantine() async throws {
        let w = Wire(), a = makeApp(w)
        let first = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "AAA", product: "POS-80", locationID: 0x0110_0000,
                               interfaceNumber: 0, sessionID: 21)
        a.detect.apply([first])
        a.selectUSB(first.id)
        a.dispatch.frameInterrupted(.usb(first))
        a.detect.apply([])
        let again = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "AAA", product: "POS-80", locationID: 0x0110_0000,
                               interfaceNumber: 0, sessionID: 22)
        a.detect.apply([again])
        XCTAssertEqual(a.restartNeeded, ["01100000"], "the same printer attached again is still waiting")
        a.detect.apply([])
        let other = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "BBB", product: "POS-80", locationID: 0x0110_0000,
                               interfaceNumber: 0, sessionID: 23)
        a.detect.apply([other])
        XCTAssertEqual(a.restartNeeded, [], "another device at that port")
        await a.shutdown()
    }

    // MARK: 6. Quitting is final

    func testReopeningTheWindowDuringQuitKeepsEverythingRefused() async throws {
        let w = Wire(), b = Barrier(), a = makeApp(w)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake" }
        w.writeHook = { _, _ in await b.wait() }
        let send = Task { await a.pos.send(G80.clearLogo) }
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        let quit = Task { await a.prepareToQuit() }
        guard await eventually(.seconds(3), { a.dispatch.closing }) else { b.release(); return XCTFail() }
        a.windowOpened()
        b.release()
        await quit.value
        _ = await send.value
        await a.windowLifecycleSettled()
        XCTAssertTrue(a.dispatch.closing)
        let ok = await a.pos.send(Data([42]))
        XCTAssertFalse(ok, "\(w.events)")
    }

    func testASecondQuitJoinsTheFirst() async throws {
        let w = Wire(), b = Barrier(), a = makeApp(w)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake" }
        w.writeHook = { _, _ in await b.wait() }
        let send = Task { await a.pos.send(G80.clearLogo) }
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        a.windowClosed()
        var done = 0
        let q = Task { await a.prepareToQuit(); done += 1 }
        let r = Task { await a.prepareToQuit(); done += 1 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(done, 0, "both wait for the frame")
        b.release()
        await q.value
        await r.value
        _ = await send.value
        XCTAssertEqual(done, 2)
        XCTAssertTrue(a.dispatch.closing)
        XCTAssertEqual(w.events, ["open serial fake", "serial fake " + G80.clearLogo.map { String(format: "%02X", $0) }.joined(separator: " "),
                                  "close serial fake"])
    }

    // MARK: 7. Slow serial links

    /// At 1200 baud a write that could not finish in 30 minutes is refused before the port opens.
    func testASlowSerialLinkRefusesAWriteThatCannotFinish() async throws {
        let w = Wire(), a = makeApp(w, tool: .g80)
        a.updateSettings { $0.port = .com; $0.serialPath = "/dev/cu.fake"; $0.baudRate = 1200 }
        a.dispatch.serialPresent = { _ in true }
        let big = Data(count: Session.largestWrite(bytesPerSecond: 120) + 1)
        a.g80.run(try XCTUnwrap(a.g80.prepare(.send([big]))))
        let done = await eventually { !a.g80.busy }
        XCTAssertTrue(done)
        XCTAssertEqual(a.g80.alert, "Too large to send in one transfer")
        XCTAssertEqual(w.events, [], "nothing opened")
    }

    // MARK: 8. Timed sends

    /// A timed frame stopped by its Stop button, then cut by the transport: the failure is still
    /// reported, logged and quarantined.
    func testAStoppedTimedFrameThatFailsIsStillReported() async throws {
        let m = MockTransport(maxWrite: 1, holdAfter: 3, failAfter: 4)
        var e = AppEnvironment()
        e.deviceTransports = { _ in m }
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        e.defaults = temporaryDefaults()
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        a.g80.run(try XCTUnwrap(a.g80.prepare(.timedSend(G80.clearLogo, every: .milliseconds(10)))))
        guard await eventually(.seconds(3), { m.holding }) else { m.releaseHold(); return XCTFail() }
        a.g80.toggleTimer(send: true)
        XCTAssertEqual(a.g80.notice, "Finishing the transfer…", "Stop says the frame is being finished")
        m.releaseHold()
        await a.g80.stopAll()
        XCTAssertEqual(m.bytesWritten, 4)
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        XCTAssertTrue(a.log.entries.contains { $0.note?.contains("4 of 15") == true }, a.log.exportText())
        XCTAssertNotNil(a.g80.alert)
    }

    /// The send of a stopped run that lands after a new run started counts for the stopped run.
    func testALateSendOfAStoppedRunCountsForThatRun() async throws {
        let w = Wire(), b = Barrier(), a = makeApp(w, tool: .g80)
        w.respond = { $0 == G80.live ? Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F]) : nil }
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        w.writeHook = { _, data in if data == Data([41]) { await b.wait() } }
        a.g80.toggleTimer(send: false)
        a.g80.run(try XCTUnwrap(a.g80.prepare(.timedSend(Data([41]), every: .milliseconds(10)))))
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        a.g80.toggleTimer(send: true)
        a.g80.run(try XCTUnwrap(a.g80.prepare(.timedSend(Data([42]), every: .milliseconds(200)))))
        b.release()
        guard await eventually(.seconds(3), { w.writes.contains { $0.hasSuffix(" 2A") } }) else { return XCTFail() }
        XCTAssertEqual(a.g80.notice, "Timed send stopped. Sends completed: 1.", "the stopped run's own count")
        a.g80.toggleTimer(send: true)
        XCTAssertEqual(a.g80.notice, "Timed send stopped. Sends completed: 1.", "\(w.writes)")
        await a.shutdown()
    }

    // MARK: Ordinary bytes that look like a definition

    /// A raster print holding `1C 71` runs to the end once it started; Cancel says so.
    func testCancelOfARasterHoldingFSqSaysItIsFinishing() async throws {
        let m = MockTransport(maxWrite: 1, holdAfter: 10)
        var e = AppEnvironment()
        e.deviceTransports = { _ in m }
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        e.defaults = temporaryDefaults()
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        let raster = Data([0x1D, 0x76, 0x30, 0, 2, 0, 2, 0, 0x1C, 0x71, 1, 2])
        a.g80.submit(.send([raster], skipUSBProbe: true))
        guard await eventually(.seconds(3), { m.holding }) else { m.releaseHold(); return XCTFail() }
        a.g80.cancel()
        XCTAssertTrue(a.g80.finishing)
        XCTAssertEqual(a.g80.notice, "Finishing the transfer…")
        m.releaseHold()
        await a.g80.stopAll()
        XCTAssertEqual(m.written, raster)
        XCTAssertEqual(a.restartNeeded, [])
    }
}

// MARK: - Fakes

/// A channel whose first write hands three bytes to the device, then loses the completion:
/// the caller cannot tell how much arrived.
final class LostCompletionPipe: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _received = Data()
    let barrier = Barrier()
    var received: Data { lock.withLock { _received } }
    func writeSome(_ p: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        let first = lock.withLock { _received.isEmpty }
        if first {
            lock.withLock { _received.append(contentsOf: p.prefix(3)) }
            barrier.block()
            throw TransportError.timeout(operation: .write, expected: p.count, count: 0, transferred: Data())
        }
        lock.withLock { _received.append(contentsOf: p) }
        return p.count
    }
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int { 0 }
    func discardInput() {}
    func closeChannel() {}
}

actor LostCompletionPort: ChannelBackedTransport {
    nonisolated let endpoint = TransportEndpoint(kind: .mock, id: "lost", displayName: "lost")
    let runner = ChannelRunner(label: "LostCompletion")
    var log: TrafficLog?
    nonisolated let pipe = LostCompletionPipe()
    func open() async throws { try await runner.open { [pipe] _ in pipe } }
}

/// A serial channel that accepts every byte into its driver buffer; its drain succeeds or
/// stalls past the deadline. No device is opened.
final class FakeSerialChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _drains = 0
    private var _fails = false
    var drains: Int { lock.withLock { _drains } }
    var drainFails: Bool {
        get { lock.withLock { _fails } }
        set { lock.withLock { _fails = newValue } }
    }
    func writeSome(_ p: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int { p.count }
    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int { 0 }
    func discardInput() {}
    func closeChannel() {}
    func drain(timeout: TimeInterval) throws {
        let fails = lock.withLock { () -> Bool in
            _drains += 1
            return _fails
        }
        if fails { throw TransportError.timeout(operation: .write, expected: 0, count: 0, transferred: Data()) }
    }
}

actor FakeSerialPort: ChannelBackedTransport {
    nonisolated let endpoint = TransportEndpoint(kind: .serial, id: "fake", displayName: "fake")
    let runner = ChannelRunner(label: "FakeSerial")
    var log: TrafficLog?
    nonisolated let channel = FakeSerialChannel()
    func open() async throws { try await runner.open { [channel] _ in channel } }
}
