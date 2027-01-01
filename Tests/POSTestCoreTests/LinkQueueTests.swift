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
        await link.setTarget(.usb(locationID: nil, interfaceNumber: nil))
        let steps = try POSLogo.fsqMultiDownload(images)
        XCTAssertEqual(steps.count, 4)
        XCTAssertTrue(steps.dropFirst().allSatisfy { $0.pause == .milliseconds(200) })

        let download = Task { try await link.send(steps) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 2 }
        let auto = Task {
            await AutoSend.run(cycleMilliseconds: 1, payload: self.tick, limit: 3, send: { try await link.send($0) })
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
        await link.setTarget(.serial(path: "/dev/null-test", configuration: SerialConfiguration()))
        // The first send arms a 10 ms idle timer; the second waits through two 60 ms pauses.
        let first = Task { try await link.send([POSStep(Data([1]), pause: .milliseconds(60)), POSStep(Data([2]), pause: .milliseconds(60))]) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let second = Task { try await link.send([POSStep(Data([3]), pause: .milliseconds(60)), POSStep(Data([4]))]) }
        try await waitUntil { await link.queuedCalls == 2 }
        let third = Task { try await link.send(Data([5])) }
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

    func testTargetChangeWaitsForRunningSend() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        await link.setTarget(.usb(locationID: nil, interfaceNumber: nil))
        let steps = try POSLogo.fsqMultiDownload(images)
        let download = Task { try await link.send(steps) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        await link.setTarget(nil)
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
        await link.setTarget(.usb(locationID: nil, interfaceNumber: nil))
        let long = Task { try await link.send([POSStep(Data([1]), pause: .milliseconds(80)), POSStep(Data([2]))]) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let queued = Task { try await link.send(Data([9])) }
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

    /// A request keeps the destination it was accepted for, and the link refuses it, with
    /// nothing sent, when the shared target changed while it waited in the queue.
    func testQueuedRequestIsRefusedWhenTheTargetChangedWhileItWaited() async throws {
        let (factory, made) = makeFactory()
        let link = POSLink(factory: factory.factory)
        let a = POSTarget.net(host: "10.0.0.1", port: 9100, connectTimeout: .seconds(1))
        let b = POSTarget.net(host: "10.0.0.2", port: 9100, connectTimeout: .seconds(1))
        let usb = POSTarget.usb(locationID: 0x0110_0000, interfaceNumber: 0, sessionID: 7)
        let first = POSRequest(target: usb, generation: link.targetGeneration.current)
        let long = Task { try await link.send([POSStep(Data([1]), pause: .milliseconds(80)), POSStep(Data([2]))], to: first) }
        try await waitUntil { (await made.items.first?.writes.count ?? 0) >= 1 }
        let accepted = POSRequest(target: a, generation: link.targetGeneration.current)
        let queued = Task { try await link.send([POSStep(Data([9]))], to: accepted) }
        try await waitUntil { await link.queuedCalls == 2 }
        // The user picks another printer while the request waits.
        link.targetGeneration.advance()
        await link.setTarget(b)
        _ = try await long.value
        do {
            _ = try await queued.value
            XCTFail("a stale request was sent")
        } catch {
            XCTAssertEqual(error as? POSLinkError, .staleTarget)
        }
        XCTAssertEqual(factory.targets, [usb], "nothing was opened for A or B")
        let fresh = POSRequest(target: b, generation: link.targetGeneration.current)
        _ = try await link.send([POSStep(Data([5]))], to: fresh)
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
            let n = try await link.send(steps, to: POSRequest(target: usb, generation: link.targetGeneration.current))
            wire.append("download done")
            return n
        }
        try await waitUntil { (await lock.withLock { made["\(usb)"] }?.writes.count ?? 0) >= 2 }
        let temporary = POSTarget.net(host: "127.0.0.1", port: 9100, connectTimeout: .seconds(1))
        let test = Task {
            try await link.sendOnce(Data("TEST".utf8), to: temporary)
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
        _ = try await link.send([POSStep(Data([1]))], to: .explicit(usb))
        _ = try await link.send([POSStep(Data([2]))], to: .explicit(net))
        XCTAssertEqual(factory.targets, [usb, net])
        let usbWrites = await made.items[0].writes
        let netWrites = await made.items[1].writes
        XCTAssertEqual(usbWrites, [Data([1])])
        XCTAssertEqual(netWrites, [Data([2])])
        await link.close()
    }
}
