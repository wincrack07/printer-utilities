import XCTest
import PrinterKit
import POSTestCore
@testable import UtilitiesCore

@MainActor
final class AutoDetectTests: XCTestCase {
    let g80 = USBPrinter(vendorID: 0x28E9, productID: 0x0101, serialNumber: "G1", product: "GP-G80",
                         manufacturer: "Gainscha", locationID: 0x01100000, sessionID: 200)
    let pos = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "P1", product: "POS-80",
                         manufacturer: "Winbond", locationID: 0x01200000, sessionID: 100)

    /// Feed snapshots through a real AsyncStream, as USBPrinterTransport.devices() does.
    private func feed(_ detect: USBAutoDetect, _ snapshots: [[USBPrinter]]) async {
        let (stream, continuation) = AsyncStream<[USBPrinter]>.makeStream()
        for list in snapshots { continuation.yield(list) }
        continuation.finish()
        await detect.run(stream)
    }

    func testLaunchWithNoPrinterSelectsNothing() async {
        let detect = USBAutoDetect(tool: .pos, kind: .tcp)
        await feed(detect, [[]])
        XCTAssertNil(detect.selectedID)
        XCTAssertEqual(detect.kind, .tcp)
        XCTAssertEqual(detect.tool, .pos)
        XCTAssertNil(detect.event)
    }

    func testLaunchWithOnePrinterSelectsItAndSuggestsTheTool() async {
        let detect = USBAutoDetect(tool: .g80, kind: .serial)
        await feed(detect, [[pos]])
        XCTAssertEqual(detect.selectedID, pos.id)
        XCTAssertEqual(detect.kind, .usb)
        XCTAssertEqual(detect.tool, .pos)
        XCTAssertEqual(detect.event, .found(pos))
    }

    func testLaunchWithTwoPrintersSelectsTheMostRecentlyAttached() async {
        let detect = USBAutoDetect(tool: .pos)
        await feed(detect, [[pos, g80]])
        XCTAssertEqual(detect.selectedID, g80.id)
        XCTAssertEqual(detect.tool, .g80)
        // Without session IDs the first one wins.
        let a = USBPrinter(vendorID: 1, productID: 1, locationID: 1)
        let b = USBPrinter(vendorID: 2, productID: 2, locationID: 2)
        let other = USBAutoDetect()
        await feed(other, [[a, b]])
        XCTAssertEqual(other.selectedID, a.id)
        other.select(b.id)
        XCTAssertEqual(other.selected, b)
    }

    func testAttachDetachAndReattach() async {
        let detect = USBAutoDetect(tool: .pos, kind: .tcp)
        var removed: [USBPrinter] = []
        detect.onRemoved = { removed.append($0) }
        detect.apply([])
        detect.apply([g80])
        XCTAssertEqual(detect.selectedID, g80.id)
        XCTAssertEqual(detect.kind, .usb)
        XCTAssertEqual(detect.tool, .g80)
        XCTAssertEqual(detect.event, .attached(g80))

        detect.kind = .serial
        detect.apply([])
        XCTAssertNil(detect.selectedID)
        XCTAssertEqual(detect.event, .removed(g80))
        XCTAssertEqual(removed, [g80])

        // Back in another port with a new session: the same serial number identifies it.
        let back = USBPrinter(vendorID: g80.vendorID, productID: g80.productID, serialNumber: "G1", product: "GP-G80",
                              manufacturer: "Gainscha", locationID: 0x01300000, sessionID: 300)
        detect.apply([back])
        XCTAssertEqual(detect.selectedID, back.id)
        XCTAssertEqual(detect.kind, .usb)
        XCTAssertEqual(detect.event, .returned(back))
    }

    func testSecondPrinterIsSelectedWhenPluggedInAndRemovalOfTheOtherKeepsIt() async {
        let detect = USBAutoDetect(tool: .pos)
        var removed = 0
        detect.onRemoved = { _ in removed += 1 }
        detect.apply([pos])
        detect.apply([pos, g80])
        XCTAssertEqual(detect.selectedID, g80.id)
        XCTAssertEqual(detect.event, .attached(g80))
        detect.apply([g80])
        XCTAssertEqual(detect.selectedID, g80.id)
        XCTAssertEqual(removed, 0)
        // A snapshot with nothing new never overrides the user's pick.
        detect.apply([g80, pos])
        detect.select(g80.id)
        detect.apply([g80, pos])
        XCTAssertEqual(detect.selectedID, g80.id)
    }

    func testManualToolChoiceIsRespected() async {
        let detect = USBAutoDetect(tool: .g80)
        detect.chooseTool(.g80)
        detect.apply([pos])
        XCTAssertEqual(detect.selectedID, pos.id)
        XCTAssertEqual(detect.tool, .g80)
        XCTAssertTrue(detect.toolChosenManually)
        detect.apply([pos, g80])
        detect.chooseTool(.pos)
        detect.apply([pos])
        detect.apply([pos, g80])
        XCTAssertEqual(detect.tool, .pos)
    }

    func testNothingChangesWhileAnOperationRuns() async {
        let detect = USBAutoDetect(tool: .pos, kind: .tcp)
        var running = true
        detect.isOperationRunning = { running }
        detect.apply([])
        detect.apply([g80])
        XCTAssertNil(detect.selectedID)
        XCTAssertEqual(detect.kind, .tcp)
        XCTAssertEqual(detect.tool, .pos)
        XCTAssertEqual(detect.event, .listed(g80))
        running = false
        detect.apply([g80, pos])
        XCTAssertEqual(detect.selectedID, pos.id)
        XCTAssertEqual(detect.tool, .pos)
    }

    func testDetectionNeverOpensOrWritesAndLeavesSerialAndNetworkAlone() async throws {
        // The app points the POS link at each selection, as here. Every transport goes
        // through the factory, so a zero count proves nothing was opened or written.
        let log = TrafficLog()
        let built = Counter()
        let link = POSLink(factory: { _ in
            built.increment()
            return MockTransport()
        }, log: log)
        let gate = PortGate()
        gate.setReleaser(.pos) { await link.close() }
        let detect = USBAutoDetect(tool: .pos, kind: .serial)
        let (stream, continuation) = AsyncStream<[USBPrinter]>.makeStream()
        let task = Task { await detect.run(stream) }
        for list in [[], [pos], [], [pos], [pos, g80], [g80], []] as [[USBPrinter]] {
            continuation.yield(list)
            while detect.printers != list { await Task.yield() }
            let selected = detect.selected
            await link.setTarget(selected.map { .usb(locationID: $0.locationID, interfaceNumber: $0.interfaceNumber) })
        }
        continuation.finish()
        await task.value
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(built.value, 0)
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertEqual(log.bytesSent, 0)
        XCTAssertFalse(gate.isBusy)
        XCTAssertNil(gate.lastOwner)
        XCTAssertEqual(detect.kind, .usb)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
