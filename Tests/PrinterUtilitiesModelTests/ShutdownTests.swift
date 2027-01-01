import XCTest
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// Closing the main window stops every piece of work that uses a printer, waits for it, and
/// only then stops USB discovery (review item 4).
@MainActor
final class ShutdownTests: XCTestCase {
    /// An app whose USB discovery is a stream the test feeds; its end is recorded on the wire.
    private func appWithDiscovery(_ wire: Wire, tool: Tool = .pos) -> (AppModel, AsyncStream<[USBPrinter]>.Continuation) {
        let (stream, continuation) = AsyncStream<[USBPrinter]>.makeStream()
        continuation.onTermination = { _ in wire.record("discovery stopped") }
        var environment = AppEnvironment()
        environment.defaults = temporaryDefaults()
        environment.posTransports = wire.posFactory
        environment.deviceTransports = wire.deviceFactory
        environment.usbSnapshots = { stream }
        environment.usbDiscover = { [] }
        let app = AppModel(settingsURL: temporarySettingsURL(), tool: tool, environment: environment)
        return (app, continuation)
    }

    func testWindowCloseStopsAutoSendAndNetMonitorThenDiscovery() async throws {
        let wire = Wire()
        let (app, discovery) = appWithDiscovery(wire)
        app.startMonitoring()
        discovery.yield([printerA])
        _ = await eventually { app.detect.selectedID == printerA.id }
        XCTAssertEqual(app.detect.kind, .usb)
        app.updateSettings { $0.cycle = 20; $0.monitorUsesPrinterIP = false; $0.monitorIP = "10.0.0.9" }
        app.pos.setAutoSend(true)
        app.pos.netMonitor.start(host: "10.0.0.9", timeout: 1)
        _ = await eventually { wire.writes.contains { $0.hasPrefix("usb") } && wire.writes.contains { $0.hasPrefix("net 10.0.0.9:4000") } }
        XCTAssertTrue(app.pos.autoSending)
        XCTAssertTrue(app.pos.netMonitor.running)

        await app.shutdown()
        XCTAssertFalse(app.pos.autoSending)
        XCTAssertFalse(app.pos.netMonitor.running)
        XCTAssertFalse(app.gate.isBusy)
        let events = wire.events
        let closed = try XCTUnwrap(events.lastIndex(of: "close usb 01100000/0#11"), "the idle POS link is closed")
        let stopped = try XCTUnwrap(events.firstIndex(of: "discovery stopped"))
        XCTAssertLessThan(closed, stopped, "discovery outlives the work that depends on it")
        let count = wire.writes.count
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(wire.writes.count, count, "nothing is sent after the window closed")
    }

    func testWindowCloseStopsG80TimersAndAwaitsThem() async throws {
        let wire = Wire()
        let (app, discovery) = appWithDiscovery(wire, tool: .g80)
        app.startMonitoring()
        discovery.yield([printerA])
        _ = await eventually { app.detect.selectedID == printerA.id }
        app.g80.interval = "20"
        app.g80.editor = "A"
        app.g80.toggleTimer(send: true)
        _ = await eventually { wire.writes.count >= 1 }
        await app.shutdown()
        XCTAssertFalse(app.g80.timing)
        XCTAssertNil(app.g80.timerDevice)
        XCTAssertFalse(app.gate.isBusy)
        let events = wire.events
        let closed = try XCTUnwrap(events.lastIndex(of: "close usb 01100000/0#11"))
        let stopped = try XCTUnwrap(events.firstIndex(of: "discovery stopped"))
        XCTAssertLessThan(closed, stopped)
        let count = wire.writes.count
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(wire.writes.count, count)
    }

    /// Reopening the window starts discovery again.
    func testReopeningTheWindowRestartsDiscovery() async throws {
        let wire = Wire()
        let (app, discovery) = appWithDiscovery(wire)
        app.startMonitoring()
        await app.shutdown()
        XCTAssertTrue(wire.events.contains("discovery stopped"))
        _ = discovery
        app.startMonitoring()
        XCTAssertTrue(app.monitoring)
        await app.shutdown()
        XCTAssertFalse(app.monitoring)
    }

    // MARK: Second review, finding 6

    /// Closing the window and reopening it at once, as RootView's onDisappear and onAppear
    /// do, leaves discovery running for the new window.
    func testQuickCloseAndReopenKeepsDiscoveryRunning() async throws {
        let wire = Wire()
        let feeds = Feeds()
        var environment = AppEnvironment()
        environment.defaults = temporaryDefaults()
        environment.posTransports = wire.posFactory
        environment.deviceTransports = wire.deviceFactory
        environment.usbSnapshots = { feeds.stream() }
        environment.usbDiscover = { [] }
        let app = AppModel(settingsURL: temporarySettingsURL(), tool: .pos, environment: environment)
        app.windowOpened()
        await app.windowLifecycleSettled()
        XCTAssertTrue(app.monitoring)
        // RootView: the old window's onDisappear, then at once the new window's onAppear.
        app.windowClosed()
        app.windowOpened()
        await app.windowLifecycleSettled()
        XCTAssertTrue(app.monitoring, "the reopened window still detects printers")
        let restarted = await eventually { feeds.count == 2 }
        XCTAssertTrue(restarted, "discovery was stopped, then started again")
        feeds.yield([printerA])
        let seen = await eventually { app.detect.printers == [printerA] }
        XCTAssertTrue(seen)
        app.windowClosed()
        await app.windowLifecycleSettled()
        XCTAssertFalse(app.monitoring)
    }

    // MARK: Second review, finding 9

    /// A POS send queued behind a G80 action is dropped when the window closes: when the
    /// G80 action ends during teardown, the send opens nothing and writes nothing.
    func testAQueuedPOSSendDoesNotRunDuringTeardown() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1" })
        let (stream, _) = AsyncStream<Void>.makeStream()
        app.g80.perform { try await app.gate.run(.g80) { for await _ in stream { break } } }
        _ = await eventually { app.gate.running[.g80] != nil }
        let send = Task { await app.pos.send(Data([0x0A])) }
        _ = await eventually { app.gate.waiting == 1 }

        await app.shutdown()
        let sent = await send.value
        XCTAssertFalse(sent)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(wire.posTargets.isEmpty, "\(wire.events)")
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")
    }

    /// While the window closes, new sends are refused; after it reopens they work again.
    func testSendsAreRefusedWhileTheWindowCloses() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1" })
        app.windowClosed()
        let during = await app.pos.send(Data([0x0A]))
        XCTAssertFalse(during)
        await app.windowLifecycleSettled()
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")
        app.windowOpened()
        await app.windowLifecycleSettled()
        let after = await app.pos.send(Data([0x0B]))
        XCTAssertTrue(after)
        XCTAssertEqual(wire.writes, ["net 10.0.0.1:9100 0B"])
        app.windowClosed()
        await app.windowLifecycleSettled()
    }
}

/// A new discovery stream per call; `yield` feeds the latest one.
final class Feeds: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [AsyncStream<[USBPrinter]>.Continuation] = []
    var count: Int { lock.withLock { continuations.count } }
    func stream() -> AsyncStream<[USBPrinter]> {
        let (stream, continuation) = AsyncStream<[USBPrinter]>.makeStream()
        lock.withLock { continuations.append(continuation) }
        return stream
    }
    func yield(_ list: [USBPrinter]) { _ = lock.withLock { continuations.last }?.yield(list) }
}
