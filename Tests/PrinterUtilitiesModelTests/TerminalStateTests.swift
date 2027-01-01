import XCTest
import Combine
import POSTestCore
@testable import PrinterKit
@testable import PrinterUtilitiesModel

/// Quitting is a latched terminal state: a window-open step queued before the quit began never
/// reopens the gate or the dispatch, and nothing is admitted afterwards (review of
/// 4070810..93fa277, finding 5).
@MainActor
final class TerminalStateTests: XCTestCase {
    private let device = AutoIPDevice(mac: [1, 2, 3, 4, 5, 6], ip: IPv4Octets(127, 0, 0, 1), mask: IPv4Octets(255, 0, 0, 0),
                                      gateway: IPv4Octets(127, 0, 0, 1), port: 9100, dhcp: false)

    func testAWindowOpenQueuedBeforeQuitDoesNotReopen() async throws {
        let interfaces = Interfaces(), wire = Wire(), a = makeApp(wire, interfaces: interfaces)
        var closed: [Bool] = []
        let watch = a.gate.$closed.sink { closed.append($0) }
        defer { watch.cancel() }
        a.windowOpened()
        let save = Task { @MainActor in
            if let op = a.pos.prepareAutoIPSave(device: device, ip: "127.0.0.2", mask: "255.0.0.0", gateway: "127.0.0.1",
                                                dhcp: false) {
                await a.pos.autoIPSave(op)
            }
        }
        await a.prepareToQuit()
        await save.value
        await a.windowLifecycleSettled()
        XCTAssertTrue(a.dispatch.closing, "the dispatch stays closed")
        XCTAssertEqual(closed.last, true, "the gate stays closed: \(closed)")
        XCTAssertTrue(interfaces.datagrams.isEmpty, "Auto Set IP Save after the quit began")
        XCTAssertNil(a.pos.prepareAutoIPSave(device: device, ip: "127.0.0.2", mask: "255.0.0.0", gateway: "127.0.0.1",
                                             dhcp: false))
        a.windowOpened()
        await a.windowLifecycleSettled()
        let sent = await a.pos.send(Data([42]))
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.events, [])
    }

    /// The dispatch itself refuses once the app quits, even if something reopens it.
    func testTheDispatchRefusesEverythingAfterTheQuit() async throws {
        let wire = Wire(), a = makeApp(wire)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        let old = try XCTUnwrap(a.pos.prepare([POSStep(Data([41]))]))
        await a.prepareToQuit()
        a.dispatch.reopen()
        XCTAssertTrue(a.dispatch.closing)
        XCTAssertNil(a.pos.prepare([POSStep(Data([42]))]))
        let stale = await a.pos.run(old)
        XCTAssertFalse(stale)
        XCTAssertEqual(wire.events, [])
    }
}
