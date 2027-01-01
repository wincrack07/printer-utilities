import XCTest
import G80Core
import POSTestCore
import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// A firmware update pins G80's Firmware tab from the moment its confirmation is accepted,
/// even while it waits for the gate, and can be cancelled only before its first HID write
/// (review item 12).
@MainActor
final class FlashPinTests: XCTestCase {
    private let bootloader = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: 0x0130_0000,
                                        product: "GD32 IAP", usagePage: nil, usage: nil,
                                        inputSize: 65, outputSize: 65, registryEntryID: 77)

    private func app(_ wire: Wire, delay: @escaping @Sendable (Duration) async throws -> Void = { _ in }) -> AppModel {
        let app = makeApp(wire, tool: .g80)
        let device = bootloader
        app.dispatch.hidDiscover = { [device] }
        app.dispatch.hidTransport = { (_: HIDPrinter) in FakeTransport(label: "hid", wire: wire) }
        app.g80.updaterDelay = delay
        app.showG80Tab(4)
        return app
    }

    /// A POS send that waits on the printer's open, so G80's flash queues behind it.
    private func holdGateWithPOS(_ app: AppModel, _ wire: Wire, _ signal: Signal) async {
        wire.openHook = { label in if label.hasPrefix("net 10.0.0.5") { await signal.wait() } }
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.5" }
        Task { _ = await app.pos.send(Data([0x0A])) }
        _ = await eventually { app.gate.isBusy }
    }

    func testQueuedFlashPinsTheFirmwareTabAndCanBeCancelled() async throws {
        let wire = Wire()
        let signal = Signal()
        let app = app(wire)
        await holdGateWithPOS(app, wire, signal)

        let firmware = try Firmware(binary: Data(repeating: 0xAA, count: 124))
        XCTAssertTrue(app.g80.flash(firmware, to: bootloader))
        XCTAssertTrue(app.g80.flashing, "pinned as soon as the confirmation is accepted")
        XCTAssertTrue(app.g80.flashCancellable)
        XCTAssertFalse(app.choose(.pos), "no tool switch")
        XCTAssertFalse(app.showG80Tab(0), "no menu shortcut to another tab")
        XCTAssertEqual(app.tab, 4)
        XCTAssertEqual(app.detect.tool, .g80)

        app.g80.cancel()
        let ended = await eventually { !app.g80.flashing }
        XCTAssertTrue(ended, "Cancel works while the flash waits")
        await signal.fire()
        _ = await eventually { !app.gate.isBusy }
        XCTAssertFalse(wire.events.contains { $0.hasPrefix("open hid") }, "nothing reached the bootloader")
        XCTAssertTrue(app.showG80Tab(0))
    }

    func testCancelIsRefusedAfterTheFirstHIDWrite() async throws {
        let wire = Wire()
        let release = Signal()
        let app = app(wire, delay: { _ in await release.wait() })
        let firmware = try Firmware(binary: Data(repeating: 0xAA, count: 124))
        let blocks = Array(firmware.blocks())
        wire.respond = { data in
            if data == Data([1]) { return Data([0]) }
            if data == firmware.erase { return Data([1]) }
            if data == blocks.last { return Data([2]) }
            return nil
        }
        XCTAssertTrue(app.g80.flash(firmware, to: bootloader))
        let wrote = await eventually { wire.writes.contains("hid 01") }
        XCTAssertTrue(wrote)
        XCTAssertFalse(app.g80.flashCancellable)
        app.g80.cancel()
        await release.fire()
        let done = await eventually { !app.g80.flashing }
        XCTAssertTrue(done)
        XCTAssertEqual(wire.writes.last, "hid 04", "the update ran to the end")
        XCTAssertEqual(app.g80.alert, "Upgrade completed. Close the print head.")
    }
}
