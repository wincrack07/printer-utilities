import XCTest
import G80Core
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// G80's administrator login expires after ten minutes of inactivity even while POS Printer
/// Test is shown, and the expiry is checked before G80's controls come back (review item 14).
@MainActor
final class AdminTimeoutTests: XCTestCase {
    private final class Clock {
        var idle: Double = 0
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    private func app(_ clock: Clock, interval: Duration) -> AppModel {
        let app = makeApp(Wire(), tool: .g80)
        app.g80.idleSeconds = { clock.idle }
        app.g80.now = { clock.now }
        app.g80.adminCheckInterval = interval
        return app
    }

    func testAdminExpiresWhileAnotherToolIsShown() async {
        let clock = Clock()
        let app = app(clock, interval: .milliseconds(10))
        app.g80.admin = .active
        XCTAssertTrue(app.choose(.pos))
        clock.idle = 601
        let locked = await eventually { app.g80.admin == .locked }
        XCTAssertTrue(locked, "the timer does not depend on G80's view being on screen")
        XCTAssertEqual(app.g80.alert, "Logged out")
    }

    func testExpiryIsCheckedBeforeG80ControlsReturn() {
        let clock = Clock()
        let app = app(clock, interval: .seconds(3600))
        app.g80.admin = .active
        app.choose(.pos)
        clock.idle = 700
        app.choose(.g80)
        XCTAssertEqual(app.g80.admin, .locked, "G80's admin controls never reappear unlocked after the timeout")
    }

    func testInactiveWindowTimeCountsWhileAnotherToolIsShown() {
        let clock = Clock()
        let app = app(clock, interval: .seconds(3600))
        app.g80.admin = .active
        app.choose(.pos)
        app.windowActivityChanged(active: false)
        clock.now += 601
        app.windowActivityChanged(active: true)
        XCTAssertEqual(app.g80.admin, .locked)
    }

    func testRecentActivityKeepsTheLogin() {
        let clock = Clock()
        let app = app(clock, interval: .seconds(3600))
        app.g80.admin = .active
        app.choose(.pos)
        clock.idle = 30
        app.choose(.g80)
        XCTAssertEqual(app.g80.admin, .active)
    }
}
