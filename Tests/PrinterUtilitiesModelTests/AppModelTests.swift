import XCTest
import POSTestCore
import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// The real app model, created the way the app creates it, sends nothing on its own.
@MainActor
final class AppModelTests: XCTestCase {
    func testLaunchStartsIdleAndWritesNothing() async throws {
        let url = temporarySettingsURL()
        let app = AppModel(settingsURL: url, tool: .pos)
        XCTAssertEqual(app.detect.tool, .pos)
        XCTAssertFalse(app.operationRunning)
        XCTAssertNil(app.consoleLease)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "launch writes no settings")
    }
}
