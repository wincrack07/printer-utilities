import XCTest
import G80Core
import POSTestCore
import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// What G80 Utility read belongs to the printer it was read from: changing the printer clears
/// it, and Write selected never sends one printer's settings to another (review item 7).
/// True the first time only.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func take() -> Bool { lock.withLock { defer { used = true }; return !used } }
}

@MainActor
final class ReadStateTests: XCTestCase {
    private let ok = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])

    /// A G80 that answers the probe and a density read.
    private func g80App(_ wire: Wire, printers: [USBPrinter], select id: String) async -> AppModel {
        let ok = self.ok
        wire.respond = { data in
            if data == G80.live { return ok }
            if data == Parameter.density.read { return Parameter.density.key + Data(count: 6) + Data([10]) }
            return nil
        }
        let app = makeApp(wire, tool: .g80)
        app.detect.apply(printers)
        app.setKind(.usb)
        app.selectUSB(id)
        app.g80.form.selected = [.density]
        return app
    }

    private func readOnA(_ app: AppModel) async {
        app.g80.readSelected()
        let read = await eventually { app.g80.read && !app.g80.busy }
        XCTAssertTrue(read)
        XCTAssertTrue(app.g80.canWriteSelected)
        app.g80.serial = "A-123"
        app.g80.model = "G80"
        app.g80.counters = [.cuts: 5]
        app.g80.status = try? Status(ok)
        app.g80.lights[.usb] = true
    }

    func testChoosingAnotherPrinterClearsWhatWasRead() async {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA, printerB], select: printerA.id)
        await readOnA(app)

        app.selectUSB(printerB.id)
        XCTAssertFalse(app.g80.read)
        XCTAssertFalse(app.g80.canWriteSelected)
        XCTAssertEqual(app.g80.serial, "")
        XCTAssertEqual(app.g80.model, "")
        XCTAssertEqual(app.g80.counters, [:])
        XCTAssertNil(app.g80.status)
        XCTAssertNil(app.g80.lights[.usb])
    }

    func testAnotherPrinterBehindAnyPrinterClearsWhatWasRead() async {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA], select: USBAutoDetect.anyPrinter)
        await readOnA(app)
        app.detect.apply([printerB])
        let cleared = await eventually { !app.g80.read && app.g80.serial.isEmpty }
        XCTAssertTrue(cleared, "Any printer now means B, which was never read")
        app.g80.writeSelected()
        XCTAssertFalse(wire.events.contains { $0.contains("01200000") }, "nothing goes to B")
    }

    func testQueuedWriteSelectedIsRefusedWhenThePrinterChangedWhileItWaited() async {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA], select: USBAutoDetect.anyPrinter)
        await readOnA(app)

        // A POS send to printer A holds the gate, so Write selected waits its turn.
        let signal = Signal()
        let first = OnceFlag()
        wire.openHook = { _ in if first.take() { await signal.wait() } }
        Task { _ = await app.pos.send(Data([0x0A])) }
        _ = await eventually { app.gate.isBusy }
        XCTAssertTrue(app.g80.canWriteSelected, "still printer A")
        app.g80.writeSelected()
        XCTAssertTrue(app.g80.busy)

        // A leaves and B arrives while the write waits.
        app.detect.apply([printerB])
        await signal.fire()
        let done = await eventually { !app.g80.busy }
        XCTAssertTrue(done)
        XCTAssertFalse(wire.events.contains { $0.contains("01200000") }, "A's settings never reach B")
        XCTAssertEqual(app.g80.alert, "The printer changed after its settings were read. Read them again.")
    }

    func testConfirmationsNameTheDestination() async {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA, printerB], select: printerB.id)
        XCTAssertEqual(app.destinationName, "POS-80 B · 01200000/0 · USB")
        app.setKind(.tcp)
        app.updateSettings { $0.printerIP = "10.0.0.5" }
        XCTAssertEqual(app.destinationName, "10.0.0.5 · Ethernet")
    }

    // MARK: Second review, finding 1

    private let ipSetterFor42 = "1F 1B 1F 91 00 49 50 0A 00 00 2A"

    /// Read IP 10.0.0.42 from A, choose B, read only density from B, tick IP: neither Write
    /// selected nor the IP row's own Set sends A's IP to B.
    func testAPartialReadOnBNeverAuthorisesAsIP() async {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA, printerB], select: printerA.id)
        let ok = self.ok
        wire.respond = { data in
            if data == G80.live { return ok }
            if data == Parameter.ip.read { return Parameter.ip.key + Data(count: 6) + Data([10, 0, 0, 42]) }
            if data == Parameter.density.read { return Parameter.density.key + Data(count: 6) + Data([10]) }
            return nil
        }
        app.g80.form.selected = [.ip]
        app.g80.readSelected()
        _ = await eventually { app.g80.read && !app.g80.busy }
        XCTAssertEqual(app.g80.form.ip, "10.0.0.42")

        app.selectUSB(printerB.id)
        app.g80.form.selected = [.density]
        app.g80.readSelected()
        let readB = await eventually { app.g80.read && !app.g80.busy }
        XCTAssertTrue(readB)
        app.g80.form.selected = [.density, .ip]
        XCTAssertFalse(app.g80.canWriteSelected, "IP was never read from B")

        app.g80.writeSelected()
        _ = await eventually { !app.g80.busy }
        app.g80.write(.ip)
        _ = await eventually { !app.g80.busy }
        XCTAssertFalse(wire.writes.contains { $0.contains(ipSetterFor42) }, "\(wire.writes)")
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("usb 01200000") && $0.contains("91 00 49 50") },
                       "no IP setter reaches B")
    }

    /// A profile loaded from a file is a deliberate source: its fields may be written to the
    /// printer that is current now, and they survive a change of printer.
    func testALoadedProfileIsAnExplicitSourceForWriteSelected() async throws {
        let wire = Wire()
        let app = await g80App(wire, printers: [printerA, printerB], select: printerA.id)
        var profile = Parameters()
        profile.ip = "10.0.0.7"
        profile.gateway = "10.0.0.1"
        profile.mac = "00:47:50:01:02:03"
        for field in Parameter.choices { profile.indices[field] = 0 }
        profile.dip.baud = 1
        profile.beep = CutBeep(enabled: 1, count: 2, duration: 3)
        try app.g80.loadProfile(profile.profile())
        app.g80.form.selected = [.ip]
        XCTAssertTrue(app.g80.canWriteSelected)
        app.selectUSB(printerB.id)
        XCTAssertEqual(app.g80.form.ip, "10.0.0.7", "a file's values are not printer-derived")
        XCTAssertTrue(app.g80.canWriteSelected)
        app.g80.writeSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(wire.writes.contains("usb 01200000/0#12 1F 1B 1F 91 00 49 50 0A 00 00 07"), "\(wire.writes)")
    }
}
