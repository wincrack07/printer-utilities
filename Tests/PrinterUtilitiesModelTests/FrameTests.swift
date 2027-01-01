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
