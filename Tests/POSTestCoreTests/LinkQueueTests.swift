import XCTest
import PrinterKit
@testable import POSTestCore

/// POSLink runs whole `send` calls one at a time in call order (rows 22–24, 100–103 and every
/// multi-write row): an AutoSend tick never lands inside a multi-step download, only one
/// COM/USB transport is opened, and the idle close never fires during or between queued sends.
final class LinkQueueTests: XCTestCase {
    private let images = [MonoBitmap(rows: ["#.......", ".#......"]), MonoBitmap(rows: ["##"]), MonoBitmap(rows: ["#", "#", "#"])]
    private let tick = Data("AUTO\r\n".utf8)

    /// Every transport the factory made, in order.
    private func makeFactory() -> (RecordingFactory, Collector<MockTransport>) {
        let made = Collector<MockTransport>()
        let factory = RecordingFactory { _, _ in
            let mock = MockTransport()
            made.append(mock)
            return mock
        }
        return (factory, made)
    }

    private func waitUntil(_ condition: @escaping () async -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !(await condition()) {
            guard ContinuousClock.now < end else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testAutoSendTickWaitsForMultiStepLogoDownload() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory, idleClose: .milliseconds(20))
        let usb = POSTarget.usb(locationID: nil, interfaceNumber: nil)
        let steps = try POSLogo.fsqMultiDownload(images)
        XCTAssertEqual(steps.count, 4)
        XCTAssertTrue(steps.dropFirst().allSatisfy { $0.pause == .milliseconds(200) })

        let download = Task { try await link.send(steps, to: usb) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 2 }
        let auto = Task {
            await AutoSend.run(cycleMilliseconds: 1, payload: self.tick, limit: 3, send: { try await link.send($0, to: usb) })
        }
        // The first tick is queued behind the download, which is still in its first 200 ms pause.
        try await waitUntil { await link.queuedCalls == 2 }
        let midway = await made.items[0].writes
        XCTAssertEqual(midway, steps.prefix(2).map(\.data))

        let downloaded = try await download.value
        let (progress, error) = await auto.value
        XCTAssertNil(error)
        XCTAssertEqual(progress, AutoSend.Progress(count: 3, bytes: 3 * tick.count))
        XCTAssertEqual(downloaded, steps.reduce(0) { $0 + $1.data.count })

        XCTAssertEqual(factory.targets.count, 1, "one transport for every queued send")
        let writes = await made.items[0].writes
        let expected = steps.map(\.data) + [tick, tick, tick]
        XCTAssertEqual(writes, expected)
        XCTAssertEqual(writes.reduce(Data(), +), expected.reduce(Data(), +))
        XCTAssertEqual(Data([0x1C, 0x71, 0x03]), writes.first)
        await link.close()
    }

    func testIdleCloseNeverFiresBetweenQueuedSends() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory, idleClose: .milliseconds(10))
        let serial = POSTarget.serial(path: "/dev/null-test", configuration: SerialConfiguration())
        // The first send arms a 10 ms idle timer; the second waits through two 60 ms pauses.
        let first = Task {
            try await link.send([POSStep(Data([1]), pause: .milliseconds(60)), POSStep(Data([2]), pause: .milliseconds(60))], to: serial)
        }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let second = Task { try await link.send([POSStep(Data([3]), pause: .milliseconds(60)), POSStep(Data([4]))], to: serial) }
        try await waitUntil { await link.queuedCalls == 2 }
        let third = Task { try await link.send(Data([5]), to: serial) }
        _ = try await first.value
        _ = try await second.value
        _ = try await third.value
        XCTAssertEqual(factory.targets.count, 1)
        let mock = try XCTUnwrap(made.items.first)
        let writes = await mock.writes
        XCTAssertEqual(writes, [Data([1]), Data([2]), Data([3]), Data([4]), Data([5])])
        var open = await mock.isOpen
        XCTAssertTrue(open)
        try await waitUntil { !(await mock.isOpen) }
        open = await mock.isOpen
        XCTAssertFalse(open)
    }

    func testCloseWaitsForRunningSend() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        let steps = try POSLogo.fsqMultiDownload(images)
        let download = Task { try await link.send(steps, to: .usb(locationID: nil, interfaceNumber: nil)) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        await link.close()
        _ = try await download.value
        let mock = try XCTUnwrap(made.items.first)
        let writes = await mock.writes
        XCTAssertEqual(writes, steps.map(\.data))
        let open = await mock.isOpen
        XCTAssertFalse(open)
        XCTAssertEqual(factory.targets.count, 1)
    }

    func testCancelledQueuedSendWritesNothing() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        let usb = POSTarget.usb(locationID: nil, interfaceNumber: nil)
        let long = Task { try await link.send([POSStep(Data([1]), pause: .milliseconds(80)), POSStep(Data([2]))], to: usb) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let queued = Task { try await link.send(Data([9]), to: usb) }
        try await waitUntil { await link.queuedCalls == 2 }
        queued.cancel()
        _ = try await long.value
        do {
            _ = try await queued.value
            XCTFail("expected cancelled")
        } catch {
            XCTAssertEqual(error as? TransportError, .cancelled)
        }
        let writes = await made.items[0].writes
        XCTAssertEqual(writes, [Data([1]), Data([2])])
        await link.close()
    }
    // MARK: Requests carry their own destination

    /// A request keeps the destination it was accepted for, and the link runs its check when
    /// its turn comes: a refusal there sends nothing and opens nothing.
    func testQueuedRequestIsRefusedWhenItsCheckFailsAtItsTurn() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        let a = POSTarget.net(host: "10.0.0.1", port: 9100, connectTimeout: .seconds(1))
        let b = POSTarget.net(host: "10.0.0.2", port: 9100, connectTimeout: .seconds(1))
        let usb = POSTarget.usb(locationID: 0x0110_0000, interfaceNumber: 0, sessionID: 7)
        let selection = Collector<String>()
        selection.append("A")
        let checked = { @Sendable (name: String) in
            POSRequest(target: name == "A" ? a : b) {
                guard selection.items.last == name else { throw POSLinkError.staleTarget }
            }
        }
        let long = Task { try await link.send([POSStep(Data([1]), pause: .milliseconds(80)), POSStep(Data([2]))], to: usb) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let queued = Task { try await link.send([POSStep(Data([9]))], to: checked("A")) }
        try await waitUntil { await link.queuedCalls == 2 }
        // The user picks another printer while the request waits.
        selection.append("B")
        _ = try await long.value
        do {
            _ = try await queued.value
            XCTFail("a stale request was sent")
        } catch {
            XCTAssertEqual(error as? POSLinkError, .staleTarget)
        }
        XCTAssertEqual(factory.targets, [usb], "nothing was opened for A or B")
        _ = try await link.send([POSStep(Data([5]))], to: checked("B"))
        XCTAssertEqual(factory.targets, [usb, b])
        await link.close()
    }

    /// One-off sends to a temporary destination (Auto Set IP Test Print, the admin port)
    /// wait in the same queue, so they never land inside a multi-step transfer, and they
    /// leave the open COM/USB port alone.
    func testTemporaryDestinationWaitsForMultiStepTransfer() async throws {
        let wire = Collector<String>()
        var made: [String: MockTransport] = [:]
        let lock = NSLock()
        let factory = RecordingFactory { target, _ in
            let mock = MockTransport()
            lock.withLock { made["\(target)"] = mock }
            return mock
        }
        let link = POSLink(factory: factory.factory)
        let usb = POSTarget.usb(locationID: 0x0110_0000, interfaceNumber: 0)
        let steps = try POSLogo.fsqMultiDownload(images)
        let download = Task {
            let n = try await link.send(steps, to: usb)
            wire.append("download done")
            return n
        }
        try await waitUntil { (await lock.withLock { made["\(usb)"] }?.writes.count ?? 0) >= 2 }
        let temporary = POSTarget.net(host: "127.0.0.1", port: 9100, connectTimeout: .seconds(1))
        let test = Task {
            try await link.send(Data("TEST".utf8), to: temporary)
            wire.append("test print done")
        }
        try await waitUntil { await link.queuedCalls == 2 }
        _ = try await download.value
        try await test.value
        XCTAssertEqual(wire.items, ["download done", "test print done"])
        let usbMock = try XCTUnwrap(lock.withLock { made["\(usb)"] })
        let usbWrites = await usbMock.writes
        XCTAssertEqual(usbWrites, steps.map(\.data))
        let usbOpen = await usbMock.isOpen
        XCTAssertTrue(usbOpen, "the per-write destination does not close the held port")
        let netWrites = await lock.withLock { made["\(temporary)"] }!.writes
        XCTAssertEqual(netWrites, [Data("TEST".utf8)])
        await link.close()
    }

    /// A NET request never reuses the COM/USB port the link holds open.
    func testPerWriteDestinationNeverReusesTheHeldPort() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        let usb = POSTarget.usb(locationID: 1, interfaceNumber: 0)
        let net = POSTarget.net(host: "10.0.0.9", port: 9100, connectTimeout: .seconds(1))
        _ = try await link.send([POSStep(Data([1]))], to: usb)
        _ = try await link.send([POSStep(Data([2]))], to: net)
        XCTAssertEqual(factory.targets, [usb, net])
        let usbWrites = await made.items[0].writes
        let netWrites = await made.items[1].writes
        XCTAssertEqual(usbWrites, [Data([1])])
        XCTAssertEqual(netWrites, [Data([2])])
        await link.close()
    }
}

/// NV definitions are frames: once their first byte is written, the caller's cancellation
/// does not cut them, over a held port or a connection per write; a transport failure in the
/// middle says how many of the frame's bytes arrived.
final class NVFrameTests: XCTestCase {
    private let images = [MonoBitmap(width: 64, height: 64), MonoBitmap(width: 64, height: 64)]

    private func hold(until mock: MockTransport) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !mock.holding {
            guard ContinuousClock.now < end else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func testCancellingAMultiLogoDefinitionOverUSBFinishesIt() async throws {
        let steps = try POSLogo.fsqMultiDownload(images)
        let mock = MockTransport(maxWrite: 1, holdAfter: steps[0].data.count + 50)
        let link = POSLink(factory: { _ in mock })
        let send = Task { try await link.send(steps, to: .usb(locationID: nil, interfaceNumber: nil)) }
        try await hold(until: mock)
        send.cancel()
        mock.releaseHold()
        let bytes = try await send.value
        XCTAssertEqual(mock.written, steps.map(\.data).reduce(Data(), +))
        XCTAssertEqual(bytes, mock.bytesWritten)
    }

    /// Over the network each image goes on its own connection; the later connections open
    /// after the caller was cancelled.
    func testCancellingAMultiLogoDefinitionOverTheNetworkFinishesIt() async throws {
        let steps = try POSLogo.fsqMultiDownload(images)
        let wire = MockTransport(maxWrite: 1, holdAfter: steps[0].data.count + 50)
        let opened = Collector<Int>()
        let link = POSLink(factory: { _ in
            opened.append(1)
            return wire
        })
        let send = Task { try await link.send(steps, to: .net(host: "127.0.0.1", port: 9100, connectTimeout: .seconds(1))) }
        try await hold(until: wire)
        send.cancel()
        wire.releaseHold()
        _ = try await send.value
        XCTAssertEqual(wire.written, steps.map(\.data).reduce(Data(), +))
        XCTAssertEqual(opened.items.count, 3, "one connection per write")
    }

    func testCancellingASingleDefinitionFinishesIt() async throws {
        let step = POSStep.nv(try POSLogo.gs8LDownload(images[0], kc1: 32, kc2: 32))
        let mock = MockTransport(maxWrite: 1, holdAfter: 40)
        let link = POSLink(factory: { _ in mock })
        let send = Task { try await link.send([step], to: .usb(locationID: nil, interfaceNumber: nil)) }
        try await hold(until: mock)
        send.cancel()
        mock.releaseHold()
        _ = try await send.value
        XCTAssertEqual(mock.written, step.data)
    }

    /// The last check before a frame stays effective: refused there, nothing is written.
    func testARefusalBeforeTheFrameSendsNothing() async throws {
        let steps = try POSLogo.fsqMultiDownload(images)
        let mock = MockTransport()
        let link = POSLink(factory: { _ in mock })
        struct Refused: Error {}
        do {
            try await link.send(steps, to: POSRequest(target: .usb(locationID: nil, interfaceNumber: nil)) { throw Refused() })
            XCTFail()
        } catch is Refused {}
        XCTAssertTrue(mock.written.isEmpty)
    }

    func testAFailureInsideAFrameCountsItsBytes() async throws {
        let steps = try POSLogo.fsqMultiDownload(images)
        let total = steps.reduce(0) { $0 + $1.data.count }
        let cut = steps[0].data.count + steps[1].data.count + 30
        let mock = MockTransport(maxWrite: 8, failAfter: cut)
        let link = POSLink(factory: { _ in mock })
        do {
            try await link.send(steps, to: .usb(locationID: nil, interfaceNumber: nil))
            XCTFail()
        } catch let error as FrameInterrupted {
            XCTAssertEqual(error.sent, cut)
            XCTAssertEqual(error.total, total)
            XCTAssertEqual(error.reason as? TransportError, .disconnected)
        }
    }

    func testNVDefinitionsAndErasuresAreFrames() throws {
        XCTAssertTrue(try POSLogo.fsqDownload(images[0]).allSatisfy(\.frame))
        XCTAssertTrue(try POSLogo.fsqMultiDownload(images).allSatisfy(\.frame))
        XCTAssertTrue(POSStep.nv(POSLogo.fsqClear).frame)
        XCTAssertFalse(POSStep(Data([0x0A])).frame)
    }
}

// MARK: - Frames that fail at their first write

/// A frame whose first write fails may have handed bytes to the printer: the request is told,
/// before the next queued call runs, and the error has an unknown delivery.
final class FrameFirstWriteTests: XCTestCase {
    private actor FailingFirstWrite: PrinterTransport {
        nonisolated let endpoint = TransportEndpoint(kind: .mock, id: "f", displayName: "f")
        private var opened = false
        var isOpen: Bool { opened }
        func open() async throws { opened = true }
        func close() async { opened = false }
        func write(_ data: Data, options: WriteOptions) async throws { throw TransportError.disconnected }
        func read(exactly count: Int, timeout: Duration) async throws -> Data { Data() }
        func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data { Data() }
        func discardInput() async throws {}
        func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data { Data() }
        func setTrafficLog(_ log: TrafficLog?) {}
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    func testAFrameWhoseFirstWriteFailsIsInterruptedWithAnUnknownDelivery() async throws {
        let link = POSLink(factory: { _ in FailingFirstWrite() })
        let told = Flag()
        let request = POSRequest(target: .net(host: "127.0.0.1", port: 9100, connectTimeout: .seconds(1)),
                                 interrupted: { told.set() }, admit: {})
        do {
            try await link.send([POSStep.nv(POSLogo.gsLClearAll)], to: request)
            XCTFail("reported as sent")
        } catch let frame as FrameInterrupted {
            XCTAssertTrue(frame.deliveryUnknown)
        }
        XCTAssertTrue(told.isSet, "the request is told, so its printer is quarantined")
    }

    func testASerialStepGetsTheTimeItsBytesNeedAtTheLineRate() {
        let slow = SerialConfiguration(baud: 1200)
        XCTAssertEqual(POSLink.serialDeadline(bytes: 184_327, configuration: slow), .seconds(184_327 / 120 + 10))
        XCTAssertEqual(POSLink.serialDeadline(bytes: 10, configuration: SerialConfiguration(baud: 9600)), .seconds(10))
    }
}
