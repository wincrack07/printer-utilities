import XCTest
import G80Core
import POSTestCore
import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// An NV definition that started is written to the end: closing the window or Cancel wait for
/// it, the probe and the final admission stay cancellable, and a transport failure in the
/// middle says how many bytes of how many arrived (decision review blocker).
@MainActor
final class FrameTests: XCTestCase {
    /// The G80 probe's reply.
    private let echo = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])
    /// The largest logo G80 Utility accepts.
    private let logo = MonoBitmap(width: 640, height: 2304)

    /// The real app, with every G80 and POS transport the same fragmenting mock.
    private func app(_ mock: MockTransport, tool: Tool = .g80) -> AppModel {
        var environment = AppEnvironment()
        environment.deviceTransports = { _ in mock }
        environment.posTransports = { _ in mock }
        environment.usbSnapshots = { AsyncStream { $0.finish() } }
        environment.usbDiscover = { [] }
        environment.defaults = temporaryDefaults()
        let app = AppModel(settingsURL: temporarySettingsURL(), tool: tool, environment: environment)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        return app
    }

    // MARK: G80 logo definition

    func testClosingTheWindowFinishesAG80LogoDefinition() async throws {
        let bytes = try G80.logos([logo])
        XCTAssertEqual(bytes.count, 184_327)
        let mock = MockTransport(replies: [echo], maxWrite: 1, holdAfter: G80.live.count + 7_284)
        let app = app(mock)
        app.g80.run(try XCTUnwrap(app.g80.prepare(.downloadLogos([logo]))))
        let started = await eventually(.seconds(10)) { mock.holding }
        XCTAssertTrue(started, "the definition started")
        app.windowClosed()
        var settled = false
        let closing = Task { @MainActor in
            await app.windowLifecycleSettled()
            settled = true
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(settled, "closing waits for the definition")
        mock.releaseHold()
        await closing.value
        XCTAssertEqual(mock.bytesWritten, G80.live.count + bytes.count, "every byte of the definition arrived")
        XCTAssertEqual(mock.written.suffix(bytes.count), bytes)
    }

    func testCancelFinishesAG80LogoDefinitionAndSaysSo() async throws {
        let bytes = try G80.logos([logo])
        let mock = MockTransport(replies: [echo], maxWrite: 1, holdAfter: G80.live.count + 12_467)
        let app = app(mock)
        app.g80.run(try XCTUnwrap(app.g80.prepare(.downloadLogos([logo]))))
        let started = await eventually(.seconds(10)) { mock.holding }
        XCTAssertTrue(started)
        app.g80.cancel()
        XCTAssertTrue(app.g80.busy, "Cancel waits for the definition")
        XCTAssertEqual(app.g80.notice, "Finishing the transfer…")
        mock.releaseHold()
        let done = await eventually(.seconds(10)) { !app.g80.busy }
        XCTAssertTrue(done)
        XCTAssertEqual(mock.bytesWritten, G80.live.count + bytes.count)
        XCTAssertNil(app.g80.notice)
    }

    /// Cancel during the probe stops the definition before its first byte.
    func testCancelDuringTheProbeSendsNoDefinition() async throws {
        let mock = MockTransport(replies: [echo], maxWrite: 1, holdAfter: 2)
        let app = app(mock)
        app.g80.run(try XCTUnwrap(app.g80.prepare(.downloadLogos([logo]))))
        let probing = await eventually { mock.holding }
        XCTAssertTrue(probing)
        app.g80.cancel()
        let done = await eventually { !app.g80.busy }
        XCTAssertTrue(done)
        mock.releaseHold()
        XCTAssertEqual(mock.bytesWritten, 2, "nothing after the cancelled probe")
    }

    func testAG80TransportFailureSaysHowManyBytesArrived() async throws {
        let mock = MockTransport(replies: [echo], maxWrite: 1024, failAfter: G80.live.count + 1_000)
        let app = app(mock)
        app.g80.run(try XCTUnwrap(app.g80.prepare(.downloadLogos([logo]))))
        let done = await eventually(.seconds(10)) { !app.g80.busy }
        XCTAssertTrue(done)
        XCTAssertEqual(app.g80.alert,
                       "The transfer stopped after 1000 of 184327 bytes. The printer may be waiting for the rest: "
                       + "switch it off and on before using it. The printer was disconnected.")
    }

    // MARK: POS NV definitions

    private func posSteps() throws -> [POSStep] {
        try POSLogo.fsqMultiDownload([MonoBitmap(width: 64, height: 64), MonoBitmap(width: 64, height: 64)])
    }

    func testCancelFinishesAPOSMultiLogoDefinition() async throws {
        let steps = try posSteps()
        let total = steps.reduce(0) { $0 + $1.data.count }
        let mock = MockTransport(maxWrite: 1, holdAfter: steps[0].data.count + 100)
        let app = app(mock, tool: .pos)
        let operation = try XCTUnwrap(app.pos.prepare(steps, success: "Download successful"))
        let run = Task { try await app.pos.attempt(operation) }
        let started = await eventually { mock.holding }
        XCTAssertTrue(started)
        run.cancel()
        mock.releaseHold()
        let bytes = try await run.value
        XCTAssertEqual(bytes, total)
        XCTAssertEqual(mock.bytesWritten, total, "the header, both images and their data")
        XCTAssertEqual(app.pos.status, "Download successful")
    }

    func testCancelFinishesASinglePOSLogoDefinition() async throws {
        let steps = try POSLogo.fsqDownload(MonoBitmap(width: 64, height: 64))
        let total = steps[0].data.count
        let mock = MockTransport(maxWrite: 1, holdAfter: 100)
        let app = app(mock, tool: .pos)
        let operation = try XCTUnwrap(app.pos.prepare(steps))
        let run = Task { try await app.pos.attempt(operation) }
        let started = await eventually { mock.holding }
        XCTAssertTrue(started)
        run.cancel()
        mock.releaseHold()
        _ = try await run.value
        XCTAssertEqual(mock.bytesWritten, total)
    }

    func testClosingTheWindowFinishesAPOSMultiLogoDefinition() async throws {
        let steps = try posSteps()
        let total = steps.reduce(0) { $0 + $1.data.count }
        let mock = MockTransport(maxWrite: 1, holdAfter: steps[0].data.count + steps[1].data.count + 10)
        let app = app(mock, tool: .pos)
        let operation = try XCTUnwrap(app.pos.prepare(steps))
        Task { await app.pos.run(operation) }
        let started = await eventually { mock.holding }
        XCTAssertTrue(started)
        app.windowClosed()
        var settled = false
        let closing = Task { @MainActor in
            await app.windowLifecycleSettled()
            settled = true
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(settled, "closing waits for the definition")
        mock.releaseHold()
        await closing.value
        XCTAssertEqual(mock.bytesWritten, total)
    }

    func testAPOSTransportFailureSaysHowManyBytesArrived() async throws {
        let steps = try posSteps()
        let total = steps.reduce(0) { $0 + $1.data.count }
        let sent = steps[0].data.count + steps[1].data.count + 20
        let mock = MockTransport(maxWrite: 16, failAfter: sent)
        let app = app(mock, tool: .pos)
        let operation = try XCTUnwrap(app.pos.prepare(steps))
        let ok = await app.pos.run(operation)
        XCTAssertFalse(ok)
        XCTAssertEqual(app.pos.status,
                       "The transfer stopped after \(sent) of \(total) bytes. The printer may be waiting for the rest: "
                       + "switch it off and on before using it. The printer was disconnected.")
    }

    // MARK: Firmware

    /// After erase begins the update cannot be cancelled or cut by closing the window, and the
    /// window's shutdown waits for it.
    func testFirmwareAfterEraseRunsToTheEndAndShutdownWaits() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .g80)
        let bootloader = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: 0x0130_0000, product: "GD32 IAP",
                                    usagePage: nil, usage: nil, inputSize: 65, outputSize: 65, registryEntryID: 77)
        app.dispatch.hidDiscover = { [bootloader] }
        app.dispatch.hidTransport = { (_: HIDPrinter) in FakeTransport(label: "hid", wire: wire) }
        app.showG80Tab(4)
        let firmware = try Firmware(binary: Data(repeating: 0xAA, count: 62 * 4))
        let blocks = Array(firmware.blocks())
        let barrier = Barrier()
        wire.respond = { data in
            if data == Data([1]) { return Data([0]) }
            if data == firmware.erase { return Data([1]) }
            if data == blocks.last { return Data([2]) }
            return nil
        }
        wire.writeHook = { _, data in if data == blocks[1] { await barrier.wait() } }
        XCTAssertTrue(app.g80.flash(firmware, to: bootloader))
        let erased = await eventually { barrier.entered }
        XCTAssertTrue(erased, "erase was acknowledged and the transfer started")
        app.g80.cancel()
        app.windowClosed()
        var settled = false
        let closing = Task { @MainActor in
            await app.windowLifecycleSettled()
            settled = true
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(settled, "closing waits for the update")
        barrier.release()
        await closing.value
        XCTAssertEqual(wire.writes.last, "hid 04", "the update ran to the end")
        XCTAssertEqual(wire.writes.filter { $0.hasPrefix("hid ") }.count, 2 + blocks.count + 1)
    }
}

// MARK: - Review of 4d31e6e

extension FrameTests {
    private func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }

    /// B1: G80's Erase logos is itself an `FS q` definition. At every byte boundary, Cancel and
    /// closing the window wait for the rest, and the frame counter covers it.
    func testErasingG80LogosIsOneFrameAtEveryByteBoundary() async throws {
        for n in 1..<G80.clearLogo.count {
            let mock = MockTransport(replies: [echo], maxWrite: 1, holdAfter: G80.live.count + n)
            let a = app(mock)
            a.g80.run(try XCTUnwrap(a.g80.prepare(.send([G80.clearLogo]))))
            guard await eventually(.seconds(3), { mock.holding }) else {
                mock.releaseHold()
                return XCTFail("no hold at \(n)")
            }
            XCTAssertEqual(a.dispatch.framesRunning, 1, "boundary \(n)")
            var settled = false
            if n.isMultiple(of: 2) {
                a.windowClosed()
                Task { @MainActor in
                    await a.windowLifecycleSettled()
                    settled = true
                }
            } else {
                a.g80.cancel()
            }
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertTrue(a.g80.busy, "boundary \(n): the erasure is still being written")
            XCTAssertFalse(settled, "boundary \(n): closing waits for it")
            mock.releaseHold()
            let done = await eventually { !a.g80.busy }
            XCTAssertTrue(done)
            await a.windowLifecycleSettled()
            XCTAssertEqual(mock.written, G80.live + G80.clearLogo, "boundary \(n)")
        }
    }

    /// B1: a definition in G80's editor is a frame: Cancel after its first byte sends the rest.
    func testADefinitionInG80sEditorIsAFrame() async throws {
        let mock = MockTransport(replies: [echo], maxWrite: 1, holdAfter: G80.live.count + 5)
        let a = app(mock)
        a.g80.hex = true
        a.g80.editor = "1B40" + hex(G80.clearLogo)
        a.g80.run(try XCTUnwrap(a.g80.prepareTransfer()))
        guard await eventually(.seconds(3), { mock.holding }) else { mock.releaseHold(); return XCTFail() }
        XCTAssertEqual(a.dispatch.framesRunning, 1)
        a.g80.cancel()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(a.g80.busy)
        mock.releaseHold()
        let done = await eventually { !a.g80.busy }
        XCTAssertTrue(done)
        XCTAssertEqual(mock.written, G80.live + Data([0x1B, 0x40]) + G80.clearLogo)
    }

    /// B1: a timed send of a definition is a frame: Stop after its first byte sends the rest.
    func testATimedSendOfADefinitionIsAFrame() async throws {
        let mock = MockTransport(maxWrite: 1, holdAfter: 4)
        let a = app(mock)
        a.g80.hex = true
        a.g80.editor = hex(G80.clearLogo)
        a.g80.interval = "20"
        a.g80.toggleTimer(send: true)
        guard await eventually(.seconds(3), { mock.holding }) else { mock.releaseHold(); return XCTFail() }
        XCTAssertEqual(a.dispatch.framesRunning, 1)
        a.g80.toggleTimer(send: true)
        mock.releaseHold()
        let stopped = await eventually { !a.g80.timing }
        XCTAssertTrue(stopped)
        XCTAssertEqual(mock.written, G80.clearLogo)
    }

    /// B1: POS bytes that hold a definition or erasure are a frame even when sent as free-form
    /// bytes: cancelling after the first byte sends the rest.
    func testPOSFreeFormDefinitionsAreFrames() async throws {
        let definitions = [POSLogo.gsLClearAll, POSLogo.fsqClear, try POSLogo.gsLClear(kc1: 32, kc2: 32),
                           try POSLogo.gs8LDownload(MonoBitmap(width: 8, height: 8), kc1: 32, kc2: 32)]
        for bytes in definitions {
            let mock = MockTransport(maxWrite: 1, holdAfter: 4)
            let a = app(mock, tool: .pos)
            let run = Task { await a.pos.send(Data([0x1B, 0x40]) + bytes) }
            guard await eventually(.seconds(3), { mock.holding }) else { mock.releaseHold(); return XCTFail() }
            XCTAssertEqual(a.dispatch.framesRunning, 1)
            run.cancel()
            try await Task.sleep(for: .milliseconds(30))
            mock.releaseHold()
            let ok = await run.value
            XCTAssertTrue(ok)
            XCTAssertEqual(mock.written, Data([0x1B, 0x40]) + bytes)
        }
    }

    /// B1: a console write of a definition counts as a frame, so quitting waits for it.
    func testAConsoleDefinitionCountsAsAFrame() async throws {
        let mock = MockTransport(maxWrite: 1, holdAfter: 3)
        let a = app(mock)
        await a.connectConsole()
        let write = try XCTUnwrap(a.prepareConsoleSend(G80.clearLogo))
        let run = Task { await a.runConsole(write) }
        guard await eventually(.seconds(3), { mock.holding }) else { mock.releaseHold(); return XCTFail() }
        XCTAssertEqual(a.dispatch.framesRunning, 1)
        mock.releaseHold()
        await run.value
        await a.disconnectConsole()
        XCTAssertEqual(mock.written, G80.clearLogo)
    }

    /// B2: quitting during a serial frame returns only after the port closed, so the serial
    /// transport's drain delivered the queued tail.
    func testQuitWaitsForThePortToClose() async throws {
        let w = Wire(), b = Barrier(), a = makeApp(w)
        a.updateSettings { $0.port = .com; $0.serialPath = "fake" }
        w.writeHook = { _, _ in await b.wait() }
        let send = Task { await a.pos.send([.nv(POSLogo.gsLClearAll)]) }
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        XCTAssertEqual(a.dispatch.framesRunning, 1)
        var quit = false
        let quitting = Task { @MainActor in
            await a.prepareToQuit()
            quit = true
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(quit, "quitting waits for the frame")
        XCTAssertNil(a.pos.prepare([POSStep(Data([42]))]), "nothing new is accepted while quitting")
        b.release()
        await quitting.value
        _ = await send.value
        XCTAssertEqual(w.events.last, "close serial fake", "\(w.events)")
    }

    /// N1: a frame that failed halfway: the send queued behind it is not sent, and nothing
    /// more goes to that printer until the restart is acknowledged.
    func testWorkQueuedBehindAFailedFrameIsNotSent() async throws {
        let w = Wire(), b = Barrier(), a = makeApp(w)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        w.openHook = { _ in
            if w.posTargets.count == 2 { await b.wait(); throw TransportError.disconnected }
        }
        let steps = try posSteps()
        let frame = Task { await a.pos.send(steps) }
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        let next = Task { await a.pos.send(Data([42])) }
        let queued = await eventually { a.pos.pendingWork == 2 }
        XCTAssertTrue(queued)
        b.release()
        let ok = await frame.value, sent = await next.value
        XCTAssertFalse(ok)
        XCTAssertFalse(sent, "the queued send is refused")
        XCTAssertEqual(w.writes, ["net 127.0.0.1:9100 1C 71 02"])
        XCTAssertEqual(a.restartNeeded, ["127.0.0.1:9100"])
        XCTAssertEqual(a.pos.status, "The last transfer to this printer stopped partway. Switch it off and on first.")
        let refused = await a.pos.send(Data([43]))
        XCTAssertFalse(refused)
        XCTAssertEqual(w.writes.count, 1)
        a.acknowledgeRestart()
        XCTAssertEqual(a.restartNeeded, [])
        let after = await a.pos.send(Data([44]))
        XCTAssertTrue(after)
        XCTAssertEqual(w.writes.last, "net 127.0.0.1:9100 2C")
    }

    /// N1: AutoSend to a printer whose frame failed stops without sending.
    func testAutoSendStopsAfterAFailedFrame() async throws {
        let w = Wire(), a = makeApp(w)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        w.openHook = { _ in if w.posTargets.count == 2 { throw TransportError.disconnected } }
        let ok = await a.pos.send(try posSteps())
        XCTAssertFalse(ok)
        let before = w.writes.count
        a.pos.setAutoSend(true)
        let stopped = await eventually { !a.pos.autoSending }
        XCTAssertTrue(stopped)
        XCTAssertEqual(w.writes.count, before)
    }

    /// N2: the bar moved to another printer while Home checked the new POS address: Home
    /// leaves the bar and the remembered family alone, and says so.
    func testHomeLeavesANewerSelectionAlone() async throws {
        let w = Wire(), b = Barrier(), defaults = temporaryDefaults(), a = makeApp(w, tool: nil, defaults: defaults)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        a.home.setFamily(.pos)
        w.openHook = { if $0.contains("127.0.0.2") { await b.wait() } }
        let op = try XCTUnwrap(a.home.prepare(.address(ip: "127.0.0.2", mask: "255.0.0.0", gateway: "127.0.0.1")))
        let run = Task { await a.home.run(op) }
        guard await eventually(.seconds(3), { b.entered }) else { b.release(); return XCTFail() }
        XCTAssertTrue(a.updateSettings { $0.printerIP = "127.0.0.3" })
        b.release()
        await run.value
        XCTAssertEqual(a.pos.settings.printerIP, "127.0.0.3")
        XCTAssertEqual(a.home.messages[.network], .failure("Sent. The printer selection changed meanwhile: nothing else was changed."))
        let families = defaults.dictionary(forKey: HomeModel.familiesKey) as? [String: String]
        XCTAssertNil(families?["tcp:127.0.0.2"])
    }
}
