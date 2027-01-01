import XCTest
import POSTestCore
import PrinterKit
@testable import PrinterUtilitiesModel

/// Net Monitor shows the host it polls, stops when that host is edited, and logs its traffic
/// (review item 16).
@MainActor
final class NetMonitorTests: XCTestCase {
    func testMonitorShowsItsHostAndLogsTraffic() async {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.monitorUsesPrinterIP = false; $0.monitorIP = "10.0.0.9" }
        app.pos.startNetMonitor()
        XCTAssertEqual(app.pos.netMonitor.host, "10.0.0.9")
        let polled = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.9:4000") } }
        XCTAssertTrue(polled)
        XCTAssertTrue(wire.logged.contains("net 10.0.0.9:4000"), "the poll goes to the traffic log")
        await app.pos.netMonitor.stopAndWait()
        XCTAssertNil(app.pos.netMonitor.host)
    }

    func testEditingTheHostStopsTheMonitorUntilStartedAgain() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.monitorUsesPrinterIP = false; $0.monitorIP = "10.0.0.9" }
        app.pos.startNetMonitor()
        _ = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.9:4000") } }

        app.updateSettings { $0.monitorIP = "10.0.0.20" }
        let stopped = await eventually { !app.pos.netMonitor.running }
        XCTAssertTrue(stopped, "a new host is not polled under the old host's name")
        XCTAssertNil(app.pos.netMonitor.host)
        XCTAssertEqual(app.pos.netMonitor.state, "The monitor IP changed. Monitoring stopped.")
        let count = wire.writes.count
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(wire.writes.count, count)
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("net 10.0.0.20") }, "the new host waits for Start")

        app.pos.startNetMonitor()
        XCTAssertEqual(app.pos.netMonitor.host, "10.0.0.20")
        let polled = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.20:4000") } }
        XCTAssertTrue(polled)
        await app.pos.netMonitor.stopAndWait()
    }

    func testOtherSettingsLeaveTheMonitorRunning() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.monitorUsesPrinterIP = false; $0.monitorIP = "10.0.0.9" }
        app.pos.startNetMonitor()
        app.updateSettings { $0.cycle = 50 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(app.pos.netMonitor.running)
        XCTAssertEqual(app.pos.netMonitor.host, "10.0.0.9")
        await app.pos.netMonitor.stopAndWait()
    }

    // MARK: Second review, finding 7

    /// Stop (the window's onDisappear) and then stopAndWait (window close) on a loop that has
    /// not finished yet, then Start again: the old loop's end never marks the new one stopped.
    func testAnOldLoopNeverStopsANewOne() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        let monitor = app.pos.netMonitor
        monitor.start(host: "10.0.0.9", timeout: 1)
        _ = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.9:4000") } }
        monitor.stop()
        await monitor.stopAndWait()
        monitor.start(host: "10.0.0.10", timeout: 1)
        let polled = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.10:4000") } }
        XCTAssertTrue(polled)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(monitor.running, "the new loop is polling")
        XCTAssertEqual(monitor.host, "10.0.0.10")
        XCTAssertNotEqual(monitor.state, "Monitoring stopped")
        await monitor.stopAndWait()
        XCTAssertFalse(monitor.running)
    }

    /// Start while the previous loop is still finishing does not run two loops.
    func testRestartWaitsForThePreviousLoop() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        let monitor = app.pos.netMonitor
        monitor.start(host: "10.0.0.9", timeout: 1)
        _ = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.9:4000") } }
        monitor.stop()
        monitor.start(host: "10.0.0.10", timeout: 1)
        let polledB = await eventually { wire.writes.contains { $0.hasPrefix("net 10.0.0.10:4000") } }
        XCTAssertTrue(polledB, "Start right after Stop runs once the old loop has finished")
        XCTAssertTrue(monitor.running)
        let afterStop = wire.writes.drop { !$0.hasPrefix("net 10.0.0.10") }
        XCTAssertFalse(afterStop.contains { $0.hasPrefix("net 10.0.0.9") }, "the old loop is gone: \(wire.writes)")
        await monitor.stopAndWait()
        XCTAssertFalse(monitor.running)
    }
}
