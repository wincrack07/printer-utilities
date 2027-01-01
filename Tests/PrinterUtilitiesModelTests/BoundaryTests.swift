import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// The fourth review's findings: every write is checked at its own boundary, a partial send
/// says how much went, confirmations match the wire, and credentials stay out of the log.
/// These probes use only APIs that existed before the fixes, so each can be run against the
/// earlier code.
@MainActor
final class BoundaryTests: XCTestCase {
    private let echo = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])
    private let partial = "1 of 2 steps sent, then it stopped. The printer selection changed or the window closed."

    private func net(_ wire: Wire) -> AppModel {
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.newIP = "127.0.0.2"
        app.pos.localAddresses = []
        return app
    }

    private func g80(_ wire: Wire, printers: [USBPrinter], select id: String) -> AppModel {
        let app = makeApp(wire, tool: .g80)
        let echo = self.echo
        wire.respond = { $0 == G80.live ? echo : nil }
        app.detect.apply(printers)
        app.selectUSB(id)
        return app
    }

    // MARK: Finding 1: POS admission per write

    /// Repro A: Set New IP blocked inside its TCP open; the window closes; the open returns.
    /// Nothing is written, the model keeps the old IP and does not report success.
    func testSetNewIPBlockedInItsOpenIsRefusedWhenTheWindowCloses() async throws {
        let wire = Wire(), app = net(wire), barrier = Barrier()
        wire.openHook = { label in if label.hasSuffix(":4000") { await barrier.wait() } }
        let operation = try XCTUnwrap(app.pos.prepareNewIP())
        let set = Task { await app.pos.setNewIP(operation, ignoreSubnet: true) }
        let entered = await eventually { barrier.entered }
        XCTAssertTrue(entered, "the open was reached")
        app.windowClosed()
        barrier.release()
        await set.value
        await app.windowLifecycleSettled()
        XCTAssertFalse(wire.writes.contains { $0.contains(":4000") }, "\(wire.events)")
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.1")
        XCTAssertNotEqual(app.pos.status, "Set successful!")
    }

    /// Repro B: two steps with a 180 ms pause; the window closes after the first write. No
    /// second connection is made and the second payload is not sent.
    func testTheNextStepIsNotSentAfterTheWindowCloses() async throws {
        let wire = Wire(), app = net(wire)
        let operation = try XCTUnwrap(app.pos.prepare([POSStep(Data([0x01]), pause: .milliseconds(180)), POSStep(Data([0x02]))]))
        let run = Task { await app.pos.run(operation) }
        let first = await eventually { wire.writes.count == 1 }
        XCTAssertTrue(first)
        app.windowClosed()
        let sent = await run.value
        await app.windowLifecycleSettled()
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.writes, ["net 127.0.0.1:9100 01"])
        XCTAssertEqual(wire.posTargets.count, 1, "no second connection")
    }

    /// Stopped between independent steps: the status says how many went, never “nothing was
    /// sent” and never success.
    func testAPartialSendSaysHowManyStepsWent() async throws {
        let wire = Wire(), app = net(wire)
        let operation = try XCTUnwrap(app.pos.prepare([POSStep(Data([0x01]), pause: .milliseconds(180)), POSStep(Data([0x02]))]))
        let run = Task { await app.pos.run(operation) }
        let first = await eventually { wire.writes.count == 1 }
        XCTAssertTrue(first)
        app.pos.settings.printerIP = "127.0.0.9"
        let sent = await run.value
        XCTAssertFalse(sent)
        XCTAssertEqual(wire.writes, ["net 127.0.0.1:9100 01"])
        XCTAssertEqual(app.pos.status, partial)
    }

    /// One frame: a multi-logo download that started is written to the end, to the printer
    /// it started on, even when the selection changes after its first step.
    func testALogoDownloadThatStartedIsFinished() async throws {
        let wire = Wire(), app = net(wire), barrier = Barrier()
        let steps = try POSLogo.fsqMultiDownload([MonoBitmap(rows: ["#"]), MonoBitmap(rows: ["##"])])
        wire.writeHook = { _, data in if data == steps[1].data { await barrier.wait() } }
        let operation = try XCTUnwrap(app.pos.prepare(steps))
        let run = Task { await app.pos.run(operation) }
        let started = await eventually { barrier.entered }
        XCTAssertTrue(started, "the frame started")
        app.pos.settings.printerIP = "127.0.0.9"
        barrier.release()
        let sent = await run.value
        XCTAssertTrue(sent, app.pos.status)
        XCTAssertEqual(wire.writes.count, 3)
        XCTAssertTrue(wire.writes.allSatisfy { $0.hasPrefix("net 127.0.0.1:9100 ") }, "\(wire.writes)")
    }

    // MARK: Finding 2: G80 admission per write

    /// Any printer resolves to B; Set IP probes B; a lower-sorting A attaches while the probe
    /// waits. B never receives the setter.
    func testG80SetterIsRefusedAfterTheProbeWhenAnyPrinterMoves() async throws {
        let wire = Wire(), app = g80(wire, printers: [printerB], select: USBAutoDetect.anyPrinter), barrier = Barrier()
        wire.writeHook = { _, data in if data == G80.live { await barrier.wait() } }
        app.g80.form.ip = "127.0.0.9"
        app.g80.write(.ip)
        let probing = await eventually { barrier.entered }
        XCTAssertTrue(probing)
        app.detect.apply([printerA, printerB])
        XCTAssertEqual(app.resolveUSB(), printerA)
        barrier.release()
        let done = await eventually { !app.g80.busy }
        XCTAssertTrue(done)
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix("7F 00 00 09") }, "\(wire.events)")
        XCTAssertEqual(app.g80.alert, "The printer selection changed before this command was sent. Nothing was sent.")
    }

    // MARK: Finding 3: the timed send joining a monitor

    /// A timed send prepared before the window closed and reopened never sends through a
    /// monitor started afterwards.
    func testAStaleTimedSendNeverRidesAFreshMonitor() async throws {
        let wire = Wire(), app = g80(wire, printers: [printerA], select: printerA.id)
        app.g80.editor = "BBBB"
        app.g80.interval = "20"
        let old = try XCTUnwrap(app.g80.prepareTimedSend())
        app.windowClosed()
        await app.windowLifecycleSettled()
        app.windowOpened()
        await app.windowLifecycleSettled()
        XCTAssertEqual(app.resolveUSB(), printerA)
        app.g80.toggleTimer(send: false)
        XCTAssertTrue(app.g80.monitoring)
        app.g80.run(old)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix("42 42 42 42") }, "\(wire.writes)")
        await app.g80.stopAll()
    }

    // MARK: Finding 5: credentials

    /// The key of `AT+LAP` is hidden in the confirmation and never reaches the traffic log.
    func testWiFiCommandKeyStaysOutOfTheLog() async throws {
        let wire = Wire(), app = net(wire)
        app.pos.settings.net.command = "AT+LAP=SSID,secret123,192.168.2.1"
        let operation = try XCTUnwrap(app.pos.prepareWiFiCommand())
        XCTAssertFalse(operation.confirmationDetail?.contains("secret123") ?? true)
        let sent = await app.pos.run(operation)
        XCTAssertTrue(sent, app.pos.status)
        let drained = await drain(app.log)
        XCTAssertTrue(drained)
        let secret = Data("secret123".utf8)
        XCTAssertFalse(app.log.entries.contains { $0.bytes.range(of: secret) != nil }, "\(app.log.exportText())")
        XCTAssertTrue(wire.writes.contains { $0.contains(":9100") }, "the printer still gets the command")
    }

    /// A free-form Wi-Fi command the redactor does not know shows none of its arguments.
    func testAnUnknownWiFiCommandShowsNoArguments() throws {
        let wire = Wire(), app = net(wire)
        app.pos.settings.net.command = "AT+CWJAP=\"test\",\"secret123\""
        let operation = try XCTUnwrap(app.pos.prepareWiFiCommand())
        let detail = try XCTUnwrap(operation.confirmationDetail)
        XCTAssertFalse(detail.contains("secret123"), detail)
        XCTAssertFalse(detail.contains("test"), detail)
    }

    // MARK: Finding 8: confirmations match the wire

    /// Beep on, duration 0 and count 0 sends `01 01 01`: the confirmation says so.
    func testBeepConfirmationShowsTheValuesSent() throws {
        let app = g80(Wire(), printers: [printerA], select: printerA.id)
        app.g80.form.beep = CutBeep(enabled: 1, count: 0, duration: 0)
        let operation = try XCTUnwrap(app.g80.prepareWrite(.beep))
        guard case .g80(.write(_, let packets, _)) = operation.command else { return XCTFail("not a write") }
        XCTAssertEqual(Array(try XCTUnwrap(packets.last).suffix(3)), [1, 1, 1])
        XCTAssertEqual(operation.confirmationDetail, "Cut beep: On · Duration: 1 · Beep count: 1")
    }

    /// A 33-character serial number is cut to 32: the confirmation shows what is sent.
    func testSerialNumberConfirmationShowsTheTruncation() throws {
        let app = g80(Wire(), printers: [printerA], select: printerA.id)
        app.g80.serial = String(repeating: "A", count: 33)
        let operation = try XCTUnwrap(app.g80.prepareSerial())
        let detail = try XCTUnwrap(operation.confirmationDetail)
        XCTAssertFalse(detail.contains(String(repeating: "A", count: 33)), detail)
        XCTAssertTrue(detail.hasPrefix(String(repeating: "A", count: 32)), detail)
    }

    /// Home's POS address summary shows the addresses as the bytes carry them.
    func testHomeAddressSummaryIsCanonical() throws {
        let (steps, detail) = try HomeCommands.pos(.address(ip: "010.000.000.050", mask: "255.255.255.000", gateway: "010.0.0.1"))
        let text = try XCTUnwrap(detail)
        XCTAssertTrue(text.contains("IP Address: 10.0.0.50"), text)
        XCTAssertTrue(text.contains("Gateway: 10.0.0.1"), text)
        XCTAssertFalse(text.contains("010."), text)
        XCTAssertEqual(steps.count, 1)
    }

    /// Home's beep-on-cut packet carries the duration and count read: the confirmation shows
    /// them as sent (a 0 read is written as 1).
    func testHomeCutBeepSummaryShowsTheValuesCarried() async throws {
        let wire = Wire(), printer = ScriptedG80(), app = makeApp(wire, tool: nil)
        printer[.beep] = [1, 0, 0]
        wire.respond = { printer.respond($0) }
        let g80 = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-001", product: "GP-G80",
                             locationID: 0x0140_0000, interfaceNumber: 0, sessionID: 21)
        app.detect.apply([g80])
        app.selectUSB(g80.id)
        await app.home.readSettings()
        let home = try XCTUnwrap(app.home.prepare(.cutBeep(false)))
        let detail = try XCTUnwrap(home.confirmationDetail)
        XCTAssertTrue(detail.contains("Duration: 1"), detail)
        XCTAssertTrue(detail.contains("Beep count: 1"), detail)
    }

    // MARK: Finding 9: one policy for “Any printer”

    /// AutoSend displaced after it sent: it says how many sends went, never “nothing was sent”.
    func testAutoSendDisplacedReportsTheSendsThatWent() async throws {
        let wire = Wire(), app = net(wire)
        app.updateSettings { $0.cycle = 20 }
        app.pos.setAutoSend(true)
        let sending = await eventually { wire.writes.count >= 1 }
        XCTAssertTrue(sending)
        app.pos.settings.printerIP = "127.0.0.9"
        let stopped = await eventually { !app.pos.autoSending }
        XCTAssertTrue(stopped)
        XCTAssertFalse(app.pos.status.contains("Nothing was sent"), app.pos.status)
        XCTAssertTrue(app.pos.status.hasPrefix("AutoSend stopped. Sends completed: "), app.pos.status)
    }

    /// The monitor's live text belongs to the printer it watched: cleared at once when the
    /// bar resolves to another printer.
    func testMonitorTextIsClearedAsSoonAsItIsStale() async throws {
        let wire = Wire(), app = g80(wire, printers: [printerB], select: USBAutoDetect.anyPrinter)
        app.g80.toggleTimer(send: false)
        let shown = await eventually { !app.g80.live.isEmpty }
        XCTAssertTrue(shown)
        app.detect.apply([printerA, printerB])
        XCTAssertEqual(app.g80.live, "")
        await app.g80.stopAll()
    }

    // MARK: Finding 7: teardown

    /// Closing the window stops Net Monitor at once, before waiting for G80's timer; no poll
    /// goes out while G80 is still being awaited.
    func testClosingStopsNetMonitorBeforeWaitingForG80() async throws {
        let wire = Wire(), app = g80(wire, printers: [printerA], select: printerA.id), barrier = Barrier()
        wire.writeHook = { label, data in if label.hasPrefix("usb"), data == G80.live { await barrier.wait() } }
        app.g80.toggleTimer(send: false)
        let ticking = await eventually { barrier.entered }
        XCTAssertTrue(ticking)
        app.pos.netMonitor.start(host: "127.0.0.1", timeout: 1)
        let polling = await eventually { wire.writes.contains { $0.hasPrefix("net 127.0.0.1:4000") } }
        XCTAssertTrue(polling)
        app.windowClosed()
        XCTAssertFalse(app.pos.netMonitor.running, "signalled at once")
        let polls = wire.writes.filter { $0.contains(":4000") }.count
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(wire.writes.filter { $0.contains(":4000") }.count, polls, "no poll after the close")
        barrier.release()
        await app.windowLifecycleSettled()
    }

    // MARK: Finding 11: dispatcher identity

    /// An operation accepted by one app is refused by another, even with equal sessions.
    func testAnOperationFromAnotherDispatchIsRefused() async throws {
        let (first, second) = (Wire(), Wire())
        let (one, two) = (net(first), net(second))
        let operation = try XCTUnwrap(one.pos.prepare(Data([0x33])))
        let sent = await two.pos.run(operation)
        XCTAssertFalse(sent)
        XCTAssertTrue(first.events.isEmpty, "\(first.events)")
        XCTAssertTrue(second.events.isEmpty, "\(second.events)")
    }

    // MARK: Finding 12: canonical addresses

    /// A validated address typed with leading zeros is routed in its canonical form.
    func testNetworkSendsUseTheCanonicalAddress() async throws {
        let wire = Wire(), app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.000.000.001" }
        app.pos.newIP = "127.0.0.2"
        await app.pos.send(Data([0x0A]))
        let operation = try XCTUnwrap(app.pos.prepareNewIP())
        await app.pos.setNewIP(operation, ignoreSubnet: true)
        XCTAssertEqual(wire.posTargets.map(Wire.label), ["net 127.0.0.1:9100", "net 127.0.0.1:4000"])
    }

    // MARK: Home

    /// Home's fixed address is two independent G80 setters. Stopped between them, the card
    /// says one of two went; the second is never written to another printer.
    func testHomeAddressStoppedBetweenPacketsSaysHowManyWent() async throws {
        let wire = Wire(), printer = ScriptedG80(), app = makeApp(wire, tool: nil), barrier = Barrier()
        wire.respond = { printer.respond($0) }
        let g80 = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-001", product: "GP-G80",
                             locationID: 0x0140_0000, interfaceNumber: 0, sessionID: 21)
        let other = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-000", product: "GP-G80",
                               locationID: 0x0100_0000, interfaceNumber: 0, sessionID: 5)
        app.detect.apply([g80])
        app.selectUSB(USBAutoDetect.anyPrinter)
        XCTAssertEqual(app.home.family, .g80)
        let home = try XCTUnwrap(app.home.prepare(.address(ip: "192.0.2.60", mask: "", gateway: "192.0.2.1")))
        guard case .g80(.labeled(let packets, _)) = home.operation.command, packets.count == 2 else {
            return XCTFail("not two setters")
        }
        wire.writeHook = { _, data in if data == packets[0] { await barrier.wait() } }
        let run = Task { await app.home.run(home) }
        let writing = await eventually { barrier.entered }
        XCTAssertTrue(writing)
        app.detect.apply([other, g80])
        XCTAssertEqual(app.resolveUSB(), other)
        barrier.release()
        await run.value
        let gateway = packets[1].map { String(format: "%02X", $0) }.joined(separator: " ")
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix(gateway) }, "\(wire.writes)")
        XCTAssertEqual(app.home.messages[.network]?.text, partial)
    }
}
