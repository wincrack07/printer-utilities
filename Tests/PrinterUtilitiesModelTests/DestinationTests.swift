import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// The real AppModel and POSAppModel never send a command to a printer other than the one
/// it was accepted for (review items 1, 2, 5 and 6).
@MainActor
final class DestinationTests: XCTestCase {
    private let stale = "The printer selection changed before this command was sent. Nothing was sent."

    /// Hold the gate with a G80 short action until `release` is called.
    private func holdGate(_ app: AppModel) async -> (Task<Void, Error>, () -> Void) {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let task = Task { @MainActor in try await app.gate.run(.g80) { for await _ in stream { break } } }
        _ = await eventually { app.gate.running[.g80] != nil }
        return (task, { continuation.yield(); continuation.finish() })
    }

    // MARK: Item 1

    /// A POS send waiting behind other work keeps its destination: the bar and imports are
    /// refused while it waits, and a change that gets through anyway makes it stale.
    func testQueuedSendNeverGoesToAPrinterChosenWhileItWaited() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1" })
        let (holder, release) = await holdGate(app)
        let send = Task { await app.pos.send(Data([0x1B, 0x40])) }
        _ = await eventually { app.gate.waiting == 1 }

        XCTAssertTrue(app.targetLocked)
        XCTAssertFalse(app.updateSettings { $0.printerIP = "10.0.0.2" }, "the bar refuses while a send waits")
        XCTAssertFalse(app.importSettings(iniData(port: .net, ip: "10.0.0.3")), "import refuses while a send waits")
        XCTAssertFalse(app.setKind(.usb))
        XCTAssertEqual(app.pos.settings.printerIP, "10.0.0.1")

        // A change that bypasses the bar (another window) still never redirects the send.
        app.pos.settings.printerIP = "10.0.0.2"
        release()
        try await holder.value
        let sent = await send.value
        XCTAssertFalse(sent)
        XCTAssertEqual(app.pos.status, stale)
        XCTAssertTrue(wire.posTargets.isEmpty, "nothing opened for either printer")

        let fresh = await app.pos.send(Data([0x0A]))
        XCTAssertTrue(fresh)
        XCTAssertEqual(wire.writes, ["net 10.0.0.2:9100 0A"])
    }

    /// AutoSend keeps the destination it started with; a selection change stops it with a
    /// message instead of moving its ticks to the new printer.
    func testAutoSendStopsInsteadOfFollowingANewPrinter() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1"; $0.cycle = 20 }
        app.pos.setAutoSend(true)
        _ = await eventually { wire.writes.count >= 1 }
        XCTAssertFalse(app.updateSettings { $0.printerIP = "10.0.0.2" })
        XCTAssertFalse(app.mayImportSettings())
        app.pos.settings.printerIP = "10.0.0.2"
        _ = await eventually { !app.pos.autoSending }
        XCTAssertFalse(app.pos.autoSending)
        // It stopped after sending: it says how many went, never that nothing was sent.
        XCTAssertTrue(app.pos.status.hasPrefix("AutoSend stopped. Sends completed: "), app.pos.status)
        XCTAssertFalse(app.pos.status.contains("Nothing was sent"), app.pos.status)
        XCTAssertTrue(wire.writes.allSatisfy { $0.hasPrefix("net 10.0.0.1:9100") }, "\(wire.writes)")
    }

    // MARK: Item 2

    /// An imported USB location is applied through the live selection only when that
    /// printer is present; the picker and the POS destination always agree.
    func testImportedUSBLocationFollowsTheLiveSelection() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([printerA, printerB])
        XCTAssertTrue(app.selectUSB(printerA.id))
        XCTAssertTrue(app.setKind(.usb))
        XCTAssertEqual(app.posDestination, .usb(printerA))

        // The file names a printer that is not connected: nothing changes, and the status says so.
        XCTAssertTrue(app.importSettings(iniData(port: .usb, usbLocation: "01300000/0")))
        XCTAssertEqual(app.detect.selectedID, printerA.id)
        XCTAssertEqual(app.posDestination, .usb(printerA))
        XCTAssertEqual(app.pos.settings.usbLocation, printerA.id)
        XCTAssertTrue(app.pos.status.contains("01300000/0"), app.pos.status)

        // The file names printer B, which is connected: the selection moves to B.
        XCTAssertTrue(app.importSettings(iniData(port: .usb, usbLocation: printerB.id)))
        XCTAssertEqual(app.detect.selectedID, printerB.id)
        XCTAssertEqual(app.posDestination, .usb(printerB))
        XCTAssertEqual(app.pos.settings.usbLocation, printerB.id)

        let sent = await app.pos.send(Data([0x0A]))
        XCTAssertTrue(sent)
        XCTAssertEqual(wire.writes, ["usb 01200000/0#12 0A"])
    }

    // MARK: Item 5

    /// Auto Set IP's Test Print waits for a multi-step POS transfer instead of opening its
    /// own connection in the middle of it.
    func testAutoIPTestPrintWaitsForAMultiStepTransfer() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        app.setKind(.usb)
        let steps = [POSStep(Data([1]), pause: .milliseconds(80)), POSStep(Data([2]), pause: .milliseconds(80)),
                     POSStep(Data([3]))]
        let transfer = Task { await app.pos.send(steps) }
        _ = await eventually { wire.writes.count == 1 }
        let test = Task { await app.pos.autoIPTestPrint(ip: "127.0.0.1", chinese: false) }
        _ = await eventually { await app.dispatch.posQueuedCalls == 2 }
        _ = await transfer.value
        await test.value
        let writes = wire.writes
        XCTAssertEqual(writes.count, 4)
        XCTAssertEqual(Array(writes.prefix(3)), ["usb 01100000/0#11 01", "usb 01100000/0#11 02", "usb 01100000/0#11 03"])
        XCTAssertTrue(writes[3].hasPrefix("net 127.0.0.1:9100 "), writes[3])
    }

    // MARK: Item 6

    /// “Any printer” resolves to one printer when AutoSend starts and stays pinned to it.
    /// When that printer is unplugged, AutoSend stops with a message; it never moves to the
    /// other printer.
    func testAnyPrinterAutoSendIsPinnedAndStopsWhenItsPrinterLeaves() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([printerA, printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        app.updateSettings { $0.cycle = 20 }
        app.pos.setAutoSend(true)
        XCTAssertEqual(app.pos.autoSendDevice, printerA)
        _ = await eventually { wire.writes.count >= 2 }
        app.detect.apply([printerB])
        _ = await eventually { !app.pos.autoSending }
        XCTAssertFalse(app.pos.autoSending)
        XCTAssertTrue(app.pos.status.hasPrefix("POS-80 A was unplugged AutoSend stopped. Sends completed: "), app.pos.status)
        XCTAssertEqual(app.status, "POS-80 A was unplugged")
        XCTAssertTrue(wire.writes.allSatisfy { $0.hasPrefix("usb 01100000/0#11") }, "\(wire.writes)")
        let pinned = POSTarget.usb(locationID: printerA.locationID, interfaceNumber: 0, sessionID: printerA.sessionID)
        XCTAssertTrue(wire.posTargets.allSatisfy { $0 == pinned }, "\(wire.posTargets)")
    }

    /// G80 and the console resolve “Any printer” the same way instead of failing.
    func testAnyPrinterResolvesForG80AndTheConsole() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .g80)
        app.detect.apply([printerA, printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        try await app.openG80()
        XCTAssertEqual(wire.deviceTargets, [.usb(printerA)])
        await app.toggleConsole()
        XCTAssertNotNil(app.connection.transport)
        XCTAssertEqual(app.consoleDevice, printerA)
        XCTAssertEqual(wire.deviceTargets, [.usb(printerA), .usb(printerA)])
        // Unplugging the pinned printer disconnects the console and lets the tools in again.
        app.detect.apply([printerB])
        _ = await eventually { app.consoleLease == nil }
        XCTAssertNil(app.connection.transport)
        XCTAssertNil(app.consoleLease)
    }

    /// G80's timed send pins its printer and stops when that attach leaves, even when
    /// another printer could take over the “Any printer” choice.
    func testAnyPrinterG80TimerStopsWhenItsPrinterLeaves() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .g80)
        app.detect.apply([printerA, printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        app.g80.interval = "20"
        app.g80.editor = "A"
        app.g80.toggleTimer(send: true)
        _ = await eventually { wire.writes.count >= 1 }
        XCTAssertEqual(app.g80.timerDevice, printerA)
        app.detect.apply([printerB])
        _ = await eventually { !app.g80.timing }
        XCTAssertFalse(app.g80.timing)
        XCTAssertTrue(wire.writes.allSatisfy { $0.hasPrefix("usb 01100000/0#11") }, "\(wire.writes)")
        XCTAssertEqual(app.status, "POS-80 A was unplugged")
    }

    // MARK: Second review, finding 2

    /// Importing a network Printer.ini while a USB printer is selected moves every tool, the
    /// console and the confirmation to the imported host.
    func testImportAcrossConnectionTypesMovesEveryToolToTheImportedHost() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .pos)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        app.setKind(.usb)
        let before = app.connection.host
        XCTAssertNotEqual(before, "10.3.4.5")

        XCTAssertTrue(app.importSettings(iniData(port: .net, ip: "10.3.4.5")))
        XCTAssertEqual(app.pos.settings.printerIP, "10.3.4.5")
        XCTAssertEqual(app.pos.settings.port, .net)
        XCTAssertEqual(app.detect.kind, .tcp)
        XCTAssertEqual(app.connection.kind, .tcp)
        XCTAssertEqual(app.connection.host, "10.3.4.5", "the console and G80 follow the import")
        XCTAssertEqual(app.destinationName, "10.3.4.5 · Ethernet")

        let sent = await app.pos.send(Data([0x0A]))
        XCTAssertTrue(sent)
        await app.toggleConsole()
        await app.disconnectConsole()
        try await app.openG80()
        XCTAssertEqual(wire.writes, ["net 10.3.4.5:9100 0A"])
        XCTAssertEqual(wire.deviceTargets.count, 2)
        for target in wire.deviceTargets {
            guard case .tcp(let host, 9100, _) = target else { return XCTFail("\(target)") }
            XCTAssertEqual(host, "10.3.4.5")
        }
    }

    /// The same holds for Port Settings changing the port and the IP in one edit.
    func testOneEditOfPortAndIPKeepsTheToolsTogether() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .pos)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        app.setKind(.usb)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.3.4.6" })
        XCTAssertEqual(app.connection.kind, .tcp)
        XCTAssertEqual(app.connection.host, "10.3.4.6")
        XCTAssertEqual(app.pos.settings.printerIP, "10.3.4.6")
        XCTAssertEqual(app.destinationName, "10.3.4.6 · Ethernet")
    }

    // MARK: Second review, finding 3

    /// Any printer with A first and B second, a POS send to A holding the gate until `release`.
    private func anyPrinterAppWithHeldGate(_ wire: Wire) async -> (AppModel, Signal) {
        let app = makeApp(wire, tool: .g80)
        app.detect.apply([printerA, printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        let signal = Signal()
        let first = OnceFlag()
        wire.openHook = { _ in if first.take() { await signal.wait() } }
        Task { _ = await app.pos.send(Data([0x0A])) }
        _ = await eventually { app.gate.isBusy }
        return (app, signal)
    }

    /// A timed send accepted under Any printer pins A at once: removing A while it waits
    /// for the gate stops it, and payload 41 never reaches B.
    func testQueuedG80TimerUnderAnyPrinterNeverMovesToB() async throws {
        let wire = Wire()
        let (app, signal) = await anyPrinterAppWithHeldGate(wire)
        app.g80.interval = "20"
        app.g80.editor = "A"
        app.g80.toggleTimer(send: true)
        XCTAssertEqual(app.g80.timerDevice, printerA, "pinned when accepted")
        app.detect.apply([printerB])
        await signal.fire()
        _ = await eventually { !app.g80.timing }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(app.g80.timing)
        XCTAssertFalse(wire.events.contains { $0.contains("01200000") }, "\(wire.events)")
    }

    /// An ordinary G80 action and the interface test accepted under Any printer keep A;
    /// if A left while they waited, they send nothing.
    func testQueuedG80ActionUnderAnyPrinterNeverMovesToB() async throws {
        let wire = Wire()
        let (app, signal) = await anyPrinterAppWithHeldGate(wire)
        app.g80.submit(.send([G80.line]))
        XCTAssertTrue(app.g80.busy)
        app.detect.apply([printerB])
        await signal.fire()
        _ = await eventually { !app.g80.busy }
        XCTAssertFalse(wire.events.contains { $0.contains("01200000") }, "\(wire.events)")
    }

    func testQueuedInterfaceTestUnderAnyPrinterNeverMovesToB() async throws {
        let wire = Wire()
        let (app, signal) = await anyPrinterAppWithHeldGate(wire)
        app.g80.tests = [.usb]
        app.g80.testInterfaces()
        app.detect.apply([printerB])
        await signal.fire()
        _ = await eventually { !app.g80.busy }
        XCTAssertFalse(wire.events.contains { $0.contains("01200000") }, "\(wire.events)")
    }

    // MARK: Second review, finding 4

    /// Send Anyway retries only the network Set New IP that raised the subnet warning. A USB
    /// printer attached while the warning is open is never sent the IP setter.
    func testSendAnywayNeverRedirectsSetNewIPToUSB() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1" })
        app.pos.localAddresses = []
        app.pos.newIP = "10.0.0.50"
        await app.pos.setNewIP()
        let prompt = try XCTUnwrap(app.pos.subnetPrompt)
        XCTAssertTrue(wire.writes.isEmpty)

        app.detect.apply([printerB])
        XCTAssertEqual(app.pos.settings.port, .usb, "the attach switched the bar to USB")
        await app.pos.sendAnyway(prompt)
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("usb") }, "\(wire.writes)")
        XCTAssertTrue(wire.writes.isEmpty, "the network operation is stale too: \(wire.writes)")
        XCTAssertEqual(app.pos.status, stale)
    }

    /// Without a change, Send Anyway sends the stored operation to the printer it named.
    func testSendAnywaySendsTheStoredOperation() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        XCTAssertTrue(app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.1" })
        app.pos.localAddresses = []
        app.pos.newIP = "10.0.0.50"
        await app.pos.setNewIP()
        let prompt = try XCTUnwrap(app.pos.subnetPrompt)
        app.pos.newIP = "10.0.0.99"
        await app.pos.sendAnyway(prompt)
        XCTAssertNil(app.pos.subnetPrompt)
        XCTAssertEqual(wire.posTargets.count, 1)
        guard case .net("10.0.0.1", 4000, _)? = wire.posTargets.first else { return XCTFail("\(wire.posTargets)") }
        XCTAssertEqual(app.pos.settings.printerIP, "10.0.0.50", "the value the warning was raised for")
    }

    // MARK: Second review, finding 5

    /// Two different printers on the same port and interface that report no USB session ID.
    private let unidentifiedA = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "AAA", product: "POS-80",
                                           locationID: 0x0130_0000, interfaceNumber: 0)
    private let unidentifiedB = USBPrinter(vendorID: 0x0483, productID: 0x7540, serialNumber: "BBB", product: "Other",
                                           locationID: 0x0130_0000, interfaceNumber: 0)

    /// With no attach identity at all, nothing is reused automatically: AutoSend does not
    /// start, and a replacement in one snapshot never receives a byte.
    func testAPrinterWithoutAttachIdentityIsNotReusedAutomatically() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([unidentifiedA])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        app.updateSettings { $0.cycle = 20 }
        app.pos.setAutoSend(true)
        _ = await eventually(.milliseconds(200)) { wire.writes.count >= 2 }
        let before = wire.writes.count
        app.detect.apply([unidentifiedB])
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(app.pos.autoSending)
        XCTAssertEqual(wire.writes.count, before, "nothing after the replacement: \(wire.writes)")
        await app.pos.stopAutoSend()
    }

    /// What G80 read from one unidentified printer never authorises a write to another that
    /// replaced it on the same port.
    func testReadStateDoesNotSurviveAReplacementWithoutAttachIdentity() async throws {
        let wire = Wire()
        let ok = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])
        wire.respond = { data in
            if data == G80.live { return ok }
            if data == Parameter.density.read { return Parameter.density.key + Data(count: 6) + Data([10]) }
            return nil
        }
        let app = makeApp(wire, tool: .g80)
        app.detect.apply([unidentifiedA])
        app.setKind(.usb)
        app.g80.form.selected = [.density]
        app.g80.readSelected()
        _ = await eventually(.milliseconds(300)) { !app.g80.busy && app.g80.read }
        app.detect.apply([unidentifiedB])
        XCTAssertEqual(app.detect.selectedID, unidentifiedB.id)
        XCTAssertFalse(app.g80.canWriteSelected, "what was read from A never authorises B")
        app.g80.writeSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertFalse(wire.writes.contains { $0.contains("A9 06 05 04 03 02 01") }, "\(wire.writes)")
    }

    /// The same two printers with their registry entry IDs, as real discovery reports them.
    private var registeredA: USBPrinter {
        USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "AAA", product: "POS-80",
                   locationID: 0x0130_0000, interfaceNumber: 0, registryEntryID: 101)
    }
    private var registeredB: USBPrinter {
        USBPrinter(vendorID: 0x0483, productID: 0x7540, serialNumber: "BBB", product: "Other",
                   locationID: 0x0130_0000, interfaceNumber: 0, registryEntryID: 202)
    }

    /// Without a session ID the registry entry identifies the attach: replacing A with B in
    /// one snapshot changes the destination key and the POS request, stops AutoSend, and the
    /// request names the attach so the transport can refuse another one.
    func testRegistryIdentityTellsAReplacementApartWithoutSessionIDs() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([registeredA])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        let destinationA = try XCTUnwrap(app.posDestination)
        XCTAssertEqual(destinationA, .usb(registeredA))
        let keyA = app.dispatch.currentKey
        app.updateSettings { $0.cycle = 20 }
        app.pos.setAutoSend(true)
        _ = await eventually { wire.writes.count >= 2 }
        XCTAssertTrue(app.pos.autoSending)

        app.detect.apply([registeredB])
        _ = await eventually { !app.pos.autoSending }
        XCTAssertFalse(app.pos.autoSending, "A's attach left")
        XCTAssertNotEqual(app.dispatch.currentKey, keyA)
        XCTAssertNotEqual(app.posDestination, destinationA)
        XCTAssertFalse(wire.posTargets.contains(.usb(locationID: 0x0130_0000, interfaceNumber: 0, sessionID: nil,
                                                     registryEntryID: 202)), "\(wire.posTargets)")
    }

    // MARK: Second review, finding 8

    /// Two printers of the same model can be told apart in a confirmation: the name carries
    /// the serial number, or the USB location when there is none.
    func testConfirmationsTellIdenticalUSBPrintersApart() {
        let wire = Wire()
        let app = makeApp(wire)
        let first = USBPrinter(vendorID: 0x0416, productID: 0x5011, product: "POS-80", locationID: 0x0110_0000, sessionID: 1)
        let second = USBPrinter(vendorID: 0x0416, productID: 0x5011, serialNumber: "SN-2", product: "POS-80",
                                locationID: 0x0120_0000, sessionID: 2)
        app.detect.apply([first, second])
        app.setKind(.usb)
        app.selectUSB(first.id)
        let a = app.destinationName
        app.selectUSB(second.id)
        let b = app.destinationName
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, "POS-80 · 01100000/0 · USB")
        XCTAssertEqual(b, "POS-80 · SN-2 · USB")
    }

    /// The destination a confirmation names is frozen when it opens: if the printer changes
    /// before the user confirms, the command is refused instead of going to the new printer.
    func testAConfirmedCommandGoesOnlyToThePrinterTheAlertNamed() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: .pos)
        app.detect.apply([printerA, printerB])
        app.setKind(.usb)
        app.selectUSB(printerA.id)
        let opened = try XCTUnwrap(app.pos.prepare(Data([0x1B, 0x40])))
        XCTAssertEqual(opened.destinationName, app.destinationName)
        app.selectUSB(printerB.id)
        let sent = await app.pos.run(opened)
        XCTAssertFalse(sent)
        XCTAssertEqual(app.pos.status, stale)
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")

        // G80 the same way: the row's Set names A, the bar moved to B.
        app.selectUSB(printerA.id)
        app.g80.form.indices[.density] = 2
        let g80Opened = try XCTUnwrap(app.g80.prepareWrite(.density))
        app.selectUSB(printerB.id)
        app.g80.run(g80Opened)
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")
    }

    /// Auto Set IP's Save names the printer selected in its own table and the values sent,
    /// not the printer in the connection bar.
    func testAutoSetIPSaveNamesItsOwnDevice() throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.detect.apply([printerA])
        app.setKind(.usb)
        app.selectUSB(printerA.id)
        let device = AutoIPDevice(mac: [0x00, 0x47, 0x50, 0x0A, 0x0B, 0x0C], ip: IPv4Octets(10, 0, 0, 20),
                                  mask: IPv4Octets(255, 255, 255, 0), gateway: IPv4Octets(10, 0, 0, 1), port: 9100, dhcp: false)
        let save = try XCTUnwrap(app.pos.prepareAutoIPSave(device: device, ip: "10.0.0.21", mask: "255.255.255.0",
                                                           gateway: "10.0.0.1", dhcp: false))
        XCTAssertTrue(save.destinationName.contains(device.macText), save.destinationName)
        XCTAssertTrue(save.destinationName.contains("10.0.0.20"), save.destinationName)
        XCTAssertFalse(save.destinationName.contains("POS-80"), save.destinationName)
        XCTAssertTrue(save.detail?.contains("10.0.0.21") == true, save.detail ?? "")
    }
}
