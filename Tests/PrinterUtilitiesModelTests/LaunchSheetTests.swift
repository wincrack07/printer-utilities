import XCTest
import POSTestCore
import PrinterKit
@testable import PrinterUtilitiesModel

/// Sheets opened by launch flags (`-POSOpenSheet`) show their screen and start nothing
/// (review item 13).
@MainActor
final class LaunchSheetTests: XCTestCase {
    private func app(launchSheet: POSSheet?, pings: Wire) -> AppModel {
        var environment = AppEnvironment()
        environment.defaults = temporaryDefaults()
        environment.posTransports = pings.posFactory
        environment.deviceTransports = pings.deviceFactory
        environment.usbSnapshots = { AsyncStream { $0.finish() } }
        environment.usbDiscover = { [] }
        environment.pinger = { host in
            pings.record("ping \(host)")
            return .milliseconds(1)
        }
        let app = AppModel(settingsURL: temporarySettingsURL(), launchSheet: launchSheet, environment: environment)
        app.updateSettings { $0.printerIP = "10.0.0.7" }
        return app
    }

    func testPingSheetFromALaunchFlagSendsNoEcho() async throws {
        let wire = Wire()
        let app = app(launchSheet: .ping, pings: wire)
        XCTAssertEqual(app.pos.mainSheet, .ping)
        app.pos.pingAppeared()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(wire.events, [], "a screenshot launch never pings the printer")
        XCTAssertFalse(app.pos.ping.running)

        app.pos.startPing()
        let pinged = await eventually { wire.events.first == "ping 10.0.0.7" }
        XCTAssertTrue(pinged, "Start still pings")
        app.pos.ping.stop()
    }

    func testPingSheetOpenedByTheUserStartsAsBefore() async {
        let wire = Wire()
        let app = app(launchSheet: nil, pings: wire)
        app.pos.mainSheet = .ping
        app.pos.pingAppeared()
        let pinged = await eventually { wire.events.first == "ping 10.0.0.7" }
        XCTAssertTrue(pinged)
        app.pos.ping.stop()
    }

    func testOnlyTheLaunchOpeningIsQuiet() async {
        let wire = Wire()
        let app = app(launchSheet: .ping, pings: wire)
        app.pos.pingAppeared()
        app.pos.mainSheet = nil
        app.pos.mainSheet = .ping
        app.pos.pingAppeared()
        let pinged = await eventually { wire.events.first == "ping 10.0.0.7" }
        XCTAssertTrue(pinged, "reopening Ping by hand pings, as the original did")
        app.pos.ping.stop()
    }
}
