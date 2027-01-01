import XCTest
import G80Core
import POSTestCore
@testable import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// What a quarantine covers and how long it lasts (review of 4070810..93fa277): it survives a
/// relaunch, unknown USB identifiers never release it, it stops every background sender and
/// every write while unacknowledged, and the network boundary takes numeric IPv4 only.
@MainActor
final class QuarantineScopeTests: XCTestCase {
    private func usb(_ serial: String?, session: UInt64, vendor: UInt16 = 0x0416, product: UInt16 = 0x5011,
                     location: UInt32 = 0x0110_0000) -> USBPrinter {
        USBPrinter(vendorID: vendor, productID: product, serialNumber: serial, product: "POS-80", locationID: location,
                   sessionID: session)
    }

    // MARK: 1. Relaunch

    /// A TCP frame loses its completion while quit waits: the quarantine recorded then is there
    /// after a relaunch, before any work is admitted.
    func testAQuarantineRecordedWhileQuittingSurvivesARelaunch() async throws {
        let port = LostCompletionPort(), wire = Wire(), defaults = temporaryDefaults(), url = temporarySettingsURL()
        var e = AppEnvironment()
        e.posTransports = { _ in port }
        e.defaults = defaults
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        let a = AppModel(settingsURL: url, environment: e)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        let frame = Task { await a.pos.send(G80.clearLogo) }
        guard await eventually(.seconds(3), { port.pipe.barrier.entered }) else { port.pipe.barrier.release(); return XCTFail() }
        let quit = Task { await a.prepareToQuit() }
        guard await eventually(.seconds(3), { a.dispatch.closing }) else { port.pipe.barrier.release(); return XCTFail() }
        port.pipe.barrier.release()
        await quit.value
        _ = await frame.value
        XCTAssertEqual(a.restartNeeded, ["127.0.0.1:9100"])

        let b = makeApp(wire, defaults: defaults, settingsURL: url)
        XCTAssertEqual(b.restartNeeded, ["127.0.0.1:9100"], "restored before any work")
        XCTAssertEqual(b.quarantined.map(\.name), ["127.0.0.1:9100"])
        let sent = await b.pos.send(Data([42]))
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.writes, [])
        XCTAssertEqual(b.pos.status, "The last transfer to this printer stopped partway. Switch it off and on first.")
        b.acknowledgeRestart("127.0.0.1:9100")
        await b.shutdown()

        let c = makeApp(wire, defaults: defaults, settingsURL: url)
        XCTAssertEqual(c.restartNeeded, [], "the acknowledgement is stored too")
        let after = await c.pos.send(Data([43]))
        XCTAssertTrue(after)
        XCTAssertEqual(wire.writes, ["net 127.0.0.1:9100 2B"])
        await c.shutdown()
    }

    /// A USB quarantine keeps the device it was recorded for across a relaunch: another device
    /// at that port is told apart, the same one is not.
    func testARestoredUSBQuarantineStillKnowsItsPrinter() async throws {
        let wire = Wire(), defaults = temporaryDefaults()
        let first = usb("AAA", session: 11)
        let a = makeApp(wire, defaults: defaults)
        a.detect.apply([first])
        a.selectUSB(first.id)
        a.dispatch.frameInterrupted(.usb(first))
        await a.shutdown()

        let b = makeApp(wire, defaults: defaults)
        XCTAssertEqual(b.restartNeeded, ["01100000"])
        XCTAssertEqual(b.quarantined.map(\.name), ["POS-80 · USB 01100000"])
        b.detect.apply([usb("AAA", session: 30)])
        XCTAssertEqual(b.restartNeeded, ["01100000"], "the same printer after the relaunch")
        b.detect.apply([])
        b.detect.apply([usb("BBB", session: 31)])
        XCTAssertEqual(b.restartNeeded, [], "another printer at that port")
        await b.shutdown()
    }

    // MARK: 2. USB identity

    /// Descriptor values a device does not report are unknown: they never prove another device.
    func testMissingUSBIdentifiersNeverReleaseAQuarantine() async throws {
        let wire = Wire(), a = makeApp(wire)
        let first = usb("AAA", session: 11)
        a.detect.apply([first])
        a.selectUSB(first.id)
        a.dispatch.frameInterrupted(.usb(first))
        a.detect.apply([])
        a.detect.apply([usb(nil, session: 12)])
        XCTAssertEqual(a.restartNeeded, ["01100000"], "no serial number")
        a.detect.apply([])
        let noVendor = usb("AAA", session: 13, vendor: 0)
        a.detect.apply([noVendor])
        XCTAssertEqual(a.restartNeeded, ["01100000"], "no vendor ID")
        a.detect.apply([])
        a.detect.apply([usb("AAA", session: 14, product: 0)])
        XCTAssertEqual(a.restartNeeded, ["01100000"], "no product ID")
        a.selectUSB(noVendor.id)
        let sent = await a.pos.send(Data([42]))
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.writes, [])
        await a.shutdown()
    }

    /// Another printer at the quarantined port may be used, but the interrupted printer's
    /// quarantine is kept: it applies again when that printer is back, without a restart.
    func testTheInterruptedPrinterIsStillQuarantinedAfterAnotherOneUsedItsPort() async throws {
        let wire = Wire(), a = makeApp(wire)
        let first = usb("AAA", session: 11)
        a.detect.apply([first])
        a.selectUSB(first.id)
        a.dispatch.frameInterrupted(.usb(first))
        a.detect.apply([])
        let other = usb("BBB", session: 14)
        a.detect.apply([other])
        XCTAssertEqual(a.restartNeeded, [])
        a.selectUSB(other.id)
        let toOther = await a.pos.send(Data([41]))
        XCTAssertTrue(toOther, "the other printer never received the broken frame")
        a.detect.apply([])
        XCTAssertEqual(a.restartNeeded, ["01100000"], "nothing at the port proves anything")
        let back = usb("AAA", session: 15)
        a.detect.apply([back])
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        a.selectUSB(back.id)
        let sent = await a.pos.send(Data([43]))
        XCTAssertFalse(sent, "the interrupted printer is back without a restart")
        XCTAssertEqual(wire.writes, ["usb 01100000/0#14 29"])
        await a.shutdown()
    }

    /// A printer with a serial number stays quarantined when it is plugged into another port.
    func testAPrinterWithASerialNumberIsQuarantinedAtAnyPort() async throws {
        let wire = Wire(), a = makeApp(wire)
        let first = usb("AAA", session: 11)
        a.detect.apply([first])
        a.selectUSB(first.id)
        a.dispatch.frameInterrupted(.usb(first))
        a.detect.apply([])
        let moved = usb("AAA", session: 16, location: 0x0120_0000)
        a.detect.apply([usb("BBB", session: 15), moved])
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        a.selectUSB(moved.id)
        let sent = await a.pos.send(Data([42]))
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.writes, [])
        await a.shutdown()
    }

    // MARK: 3. One interface, every sender

    /// A USB frame is interrupted while Net Monitor polls a network address that may be the same
    /// printer: the monitor stops at once and cannot start again, and no foreground write goes
    /// to any printer until the restart is acknowledged.
    func testAQuarantineStopsEveryBackgroundSenderAndEveryWrite() async throws {
        let wire = Wire(), a = makeApp(wire)
        a.updateSettings { $0.printerIP = "127.0.0.1"; $0.monitorUsesPrinterIP = true }
        a.detect.apply([printerA])
        a.selectUSB(printerA.id)
        a.pos.startNetMonitor()
        guard await eventually(.seconds(3), { !wire.writes.isEmpty }) else { return XCTFail() }
        wire.writeFailure = { _, data in data == G80.clearLogo ? TransportError.disconnected : nil }
        let ok = await a.pos.send(G80.clearLogo)
        XCTAssertFalse(ok)
        XCTAssertEqual(a.restartNeeded, ["01100000"])
        XCTAssertFalse(a.pos.netMonitor.running, "stopped when the quarantine was recorded")
        await a.pos.netMonitor.stopAndWait()
        let polls = wire.writes.count
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(wire.writes.count, polls)
        a.pos.startNetMonitor()
        XCTAssertFalse(a.pos.netMonitor.running, "refused to start")

        a.updateSettings { $0.port = .net }
        let manual = await a.pos.send(Data([42]))
        XCTAssertFalse(manual)
        XCTAssertEqual(a.pos.status, "POS-80 A · USB 01100000 needs a restart first. Nothing was sent.")
        a.pos.currentTab = ContentBuffer(text: "X")
        a.pos.setAutoSend(true)
        XCTAssertFalse(a.pos.autoSending)
        XCTAssertEqual(wire.writes.count, polls)

        a.acknowledgeRestart("01100000")
        let after = await a.pos.send(Data([43]))
        XCTAssertTrue(after)
        await a.shutdown()
    }

    /// AutoSend to a network printer sends nothing more once a USB printer is quarantined.
    func testAQuarantineElsewhereStopsAutoSend() async throws {
        let wire = Wire(), a = makeApp(wire)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1"; $0.cycle = 20 }
        a.pos.currentTab = ContentBuffer(text: "X")
        a.pos.setAutoSend(true)
        guard await eventually(.seconds(3), { a.pos.autoSendProgress.count >= 1 }) else { return XCTFail() }
        a.dispatch.frameInterrupted(.usb(printerA))
        let stopped = await eventually { !a.pos.autoSending }
        XCTAssertTrue(stopped)
        let count = wire.writes.count
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(wire.writes.count, count)
        await a.shutdown()
    }

    /// G80's monitor and timed send stop when any printer is quarantined, and do not start.
    func testAQuarantineStopsG80Timers() async throws {
        let wire = Wire(), a = makeApp(wire, tool: .g80)
        wire.respond = { $0 == G80.live ? Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F]) : nil }
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        a.g80.toggleTimer(send: false)
        guard await eventually(.seconds(3), { !wire.writes.isEmpty }) else { return XCTFail() }
        a.dispatch.frameInterrupted(.serial(path: "/dev/cu.other", configuration: SerialConfiguration(baud: 9600)))
        let stopped = await eventually { !a.g80.timing }
        XCTAssertTrue(stopped)
        a.g80.toggleTimer(send: false)
        XCTAssertFalse(a.g80.timing)
        await a.shutdown()
    }

    // MARK: 9. Numeric IPv4 only

    /// A host name never reaches a transport: the console and Net Monitor refuse it.
    func testAHostNameIsRefusedAtTheNetworkBoundary() async throws {
        let wire = Wire(), a = makeApp(wire)
        a.updateSettings { $0.port = .net; $0.printerIP = "localhost" }
        await a.connectConsole()
        XCTAssertNil(a.connection.transport)
        a.pos.netMonitor.start(host: "localhost", timeout: 1)
        XCTAssertFalse(a.pos.netMonitor.running)
        XCTAssertThrowsError(try a.dispatch.acceptExplicit(
            .pos(POSPayload(steps: [POSStep(Data([1]))], success: nil, effect: .none)), owner: .pos,
            destination: .tcp(host: "localhost", port: 9100, connectTimeout: nil), name: "", detail: nil))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(wire.events, [])
        await a.shutdown()
    }

    // MARK: 11. A bootloader without a location

    func testABootloaderWithoutALocationIsNeverFlashed() async throws {
        let wire = Wire(), a = makeApp(wire, tool: .g80)
        let hid = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: nil, product: "GD32 IAP", usagePage: nil,
                             usage: nil, inputSize: 65, outputSize: 65, registryEntryID: 77)
        a.dispatch.hidDiscover = { [hid] }
        a.dispatch.hidTransport = { _ in FakeTransport(label: "hid", wire: wire) }
        a.g80.updaterDelay = { _ in }
        XCTAssertFalse(a.g80.flash(try Firmware(binary: Data(repeating: 1, count: 62)), to: hid))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(wire.events, [])
        // Never keyed by a zero location.
        a.dispatch.frameInterrupted(.hid(hid))
        XCTAssertFalse(a.restartNeeded.contains("00000000"))
        XCTAssertEqual(a.restartNeeded.count, 1)
        await a.shutdown()
    }

    // MARK: 12. Cancel before the first HID report

    /// Cancel while the bootloader opens: no report reached the transport, so nothing is
    /// quarantined.
    func testCancellingAFlashBeforeItsFirstReportQuarantinesNothing() async throws {
        let wire = Wire(), a = makeApp(wire, tool: .g80), barrier = Barrier()
        let hid = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: 0x0110_0000, product: "GD32 IAP", usagePage: nil,
                             usage: nil, inputSize: 65, outputSize: 65, registryEntryID: 77)
        a.dispatch.hidDiscover = { [hid] }
        a.dispatch.hidTransport = { _ in FakeTransport(label: "hid", wire: wire) }
        wire.openHook = { _ in await barrier.wait() }
        XCTAssertTrue(a.g80.flash(try Firmware(binary: Data(repeating: 1, count: 62)), to: hid))
        guard await eventually(.seconds(3), { barrier.entered }) else { barrier.release(); return XCTFail() }
        a.g80.cancel()
        barrier.release()
        await a.g80.stopAll()
        XCTAssertEqual(wire.writes, [])
        XCTAssertEqual(a.restartNeeded, [])
        await a.shutdown()
    }
}
