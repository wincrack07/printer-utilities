import XCTest
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// A one-shot signal a fake transport's open can wait on.
actor Signal {
    private var fired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if fired { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func fire() {
        fired = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// The hex console never holds a connection without its gate lease (review item 3).
@MainActor
final class ConsoleTests: XCTestCase {
    private func slowConsole() -> (Wire, Signal, AppModel) {
        let wire = Wire()
        let signal = Signal()
        wire.openHook = { label in if label.hasPrefix("net 10.0.0.5") { await signal.wait() } }
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.5" }
        return (wire, signal, app)
    }

    /// Closing the window while the console's transport is still opening waits for the open,
    /// closes the late transport, and only then lets the other tools in.
    func testClosingDuringConsoleOpenClosesTheLateTransport() async throws {
        let (wire, signal, app) = slowConsole()
        let connect = Task { await app.connectConsole() }
        _ = await eventually { app.connection.state == .opening }
        XCTAssertNotNil(app.consoleLease)

        let disconnect = Task { await app.disconnectConsole() }
        // While the open is in flight the lease is still held: no POS send can slip in.
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertNotNil(app.consoleLease, "the lease outlives the in-flight open")
        XCTAssertEqual(app.connection.state, .closing)

        await signal.fire()
        await disconnect.value
        await connect.value
        XCTAssertNil(app.connection.transport, "a late successful open is closed, never connected")
        XCTAssertEqual(app.connection.state, .idle)
        XCTAssertNil(app.consoleLease)
        XCTAssertEqual(wire.events, ["open net 10.0.0.5:9100", "close net 10.0.0.5:9100"])

        // Console writes need a live lease: nothing is written now.
        XCTAssertNil(app.prepareConsoleSend(Data([0x1B, 0x40])))
        await app.connection.write(Data([0x1B, 0x40]), connection: app.connection.connectionID)
        XCTAssertEqual(wire.writes, [])
        // POS works again.
        let sent = await app.pos.send(Data([0x0A]))
        XCTAssertTrue(sent)
    }

    /// disconnectConsole() is idempotent, and window cleanup uses it instead of toggling.
    func testDisconnectIsIdempotentAndCloseNeverReopens() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.6" }
        await app.disconnectConsole()
        XCTAssertNil(app.consoleLease)
        XCTAssertTrue(wire.events.isEmpty)
        await app.connectConsole()
        XCTAssertNotNil(app.connection.transport)
        let send = try XCTUnwrap(app.prepareConsoleSend(Data([0x10, 0x04, 0x01])))
        await app.runConsole(send)
        XCTAssertEqual(wire.writes, ["net 10.0.0.6:9100 10 04 01"])
        await app.disconnectConsole()
        await app.disconnectConsole()
        await app.shutdown()
        XCTAssertNil(app.connection.transport)
        XCTAssertNil(app.consoleLease)
        XCTAssertEqual(wire.events.filter { $0.hasPrefix("open") }.count, 1, "cleanup never reopens the console")
    }

    /// A connection opened without the app's lease (for example by calling the connection
    /// directly) is refused, and so are writes.
    func testConsoleTransportRequiresTheLease() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.7" }
        await app.connection.connect(FakeTransport(label: "raw", wire: wire))
        XCTAssertNil(app.connection.transport)
        XCTAssertTrue(wire.events.isEmpty)
    }

    /// A console connect that waited for the gate and was cancelled by a disconnect never
    /// opens afterwards.
    func testConnectQueuedBehindTheGateIsCancelledByDisconnect() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.8" }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let holder = Task { @MainActor in try await app.gate.run(.g80) { for await _ in stream { break } } }
        _ = await eventually { app.gate.running[.g80] != nil }
        let connect = Task { await app.connectConsole() }
        _ = await eventually { app.gate.waiting == 1 }
        await app.disconnectConsole()
        continuation.yield()
        continuation.finish()
        try await holder.value
        await connect.value
        XCTAssertNil(app.consoleLease)
        XCTAssertNil(app.connection.transport)
        XCTAssertTrue(wire.events.isEmpty)
        XCTAssertFalse(app.gate.isBusy)
    }
}
