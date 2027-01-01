import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// Write paths outside the printer link (Driver Print, Auto Set IP, Find), credentials on
/// the POS link, and the console's printer. Print jobs go to a fake spooler and datagrams to a
/// fake network: nothing is submitted or broadcast.
@MainActor
final class PathTests: XCTestCase {
    private let en0 = IPv4Interface(name: "en0", address: "192.0.2.10", mask: "255.255.255.0", broadcast: "192.0.2.255")
    private let en1 = IPv4Interface(name: "en1", address: "198.51.100.10", mask: "255.255.255.0", broadcast: "198.51.100.255")
    private let device = AutoIPDevice(mac: [1, 2, 3, 4, 5, 6], ip: IPv4Octets(192, 0, 2, 50), mask: IPv4Octets(255, 255, 255, 0),
                                      gateway: IPv4Octets(192, 0, 2, 1), port: 9100, dhcp: false)

    private func foundReply(_ device: AutoIPDevice) -> Data {
        Data("XP0001FOUND".utf8) + Data(device.mac) + Data([0, 0]) + device.ip.data + device.mask.data + device.gateway.data
            + Data([0x8C, 0x23, device.dhcp ? 1 : 0])
    }

    // MARK: Driver Print

    /// System Default without a default queue is refused; it never falls back to the first queue.
    func testDriverPrintWithoutADefaultIsRefused() async {
        let spooler = FakeSpooler(queues: ["Office_Laser", "Receipt_80"], defaultQueue: nil)
        let app = makeApp(Wire(), spooler: spooler)
        app.pos.settings.driverQueue = ""
        await app.pos.driverPrint()
        XCTAssertTrue(spooler.jobs.isEmpty, "\(spooler.jobs)")
        XCTAssertEqual(app.pos.status, POSAppModel.message(for: OperationRefused.queueUnavailable))
    }

    /// A chosen queue that is not installed is refused.
    func testDriverPrintToAMissingQueueIsRefused() async {
        let spooler = FakeSpooler(queues: ["Office_Laser"], defaultQueue: "Office_Laser")
        let app = makeApp(Wire(), spooler: spooler)
        app.pos.settings.driverQueue = "Receipt_80"
        await app.pos.driverPrint()
        XCTAssertTrue(spooler.jobs.isEmpty, "\(spooler.jobs)")
    }

    /// The queue is the one chosen at the click, or the default resolved then: a change of the
    /// picker meanwhile does not move the job.
    func testDriverPrintUsesTheQueueOfTheClick() async {
        let spooler = FakeSpooler(queues: ["Office_Laser", "Receipt_80"], defaultQueue: "Receipt_80")
        let app = makeApp(Wire(), spooler: spooler)
        app.pos.settings.driverQueue = ""
        let barrier = Barrier()
        spooler.defaultHook = { await barrier.wait() }
        let print = Task { await app.pos.driverPrint() }
        let resolving = await eventually { barrier.entered }
        XCTAssertTrue(resolving)
        app.pos.settings.driverQueue = "Office_Laser"
        barrier.release()
        await print.value
        XCTAssertEqual(spooler.jobs.map(\.queue), ["Receipt_80"])
        XCTAssertEqual(spooler.jobs.first?.title, DriverTest.directTitle)
    }

    /// A window close while the default is resolved refuses the job.
    func testDriverPrintIsRefusedWhenTheWindowCloses() async {
        let spooler = FakeSpooler(queues: ["Receipt_80"], defaultQueue: "Receipt_80")
        let app = makeApp(Wire(), spooler: spooler)
        let barrier = Barrier()
        spooler.defaultHook = { await barrier.wait() }
        let print = Task { await app.pos.driverPrint() }
        let resolving = await eventually { barrier.entered }
        XCTAssertTrue(resolving)
        app.windowClosed()
        barrier.release()
        await print.value
        await app.windowLifecycleSettled()
        XCTAssertTrue(spooler.jobs.isEmpty, "\(spooler.jobs)")
    }

    // MARK: Auto Set IP and Find

    /// Save leaves from the interface chosen when it was confirmed, and is refused when that
    /// interface has gone; it never falls back to an unbound socket.
    func testAutoIPSaveUsesTheInterfaceCapturedAndRefusesWhenItIsGone() async throws {
        let interfaces = Interfaces([en0, en1])
        let app = makeApp(Wire(), interfaces: interfaces)
        app.pos.refreshLocalIP()
        app.pos.localInterfaceID = en0.id
        let save = try XCTUnwrap(app.pos.prepareAutoIPSave(device: device, ip: "192.0.2.60", mask: "255.255.255.0",
                                                           gateway: "192.0.2.1", dhcp: false))
        app.pos.localInterfaceID = en1.id
        await app.pos.autoIPSave(save)
        XCTAssertEqual(interfaces.datagrams.map(\.interface), [en0])

        app.pos.localInterfaceID = en0.id
        let second = try XCTUnwrap(app.pos.prepareAutoIPSave(device: device, ip: "192.0.2.61", mask: "255.255.255.0",
                                                             gateway: "192.0.2.1", dhcp: false))
        interfaces.list = [en1]
        await app.pos.autoIPSave(second)
        XCTAssertEqual(interfaces.datagrams.count, 1, "nothing more was sent")
        XCTAssertEqual(app.pos.status, POSAppModel.message(for: OperationRefused.interfaceGone))
    }

    /// A chosen interface that is not listed is refused when the Save is prepared.
    func testAutoIPSaveRefusesAnUnlistedInterface() {
        let interfaces = Interfaces([en0])
        let app = makeApp(Wire(), interfaces: interfaces)
        app.pos.refreshLocalIP()
        app.pos.localInterfaceID = en1.id
        XCTAssertNil(app.pos.prepareAutoIPSave(device: device, ip: "192.0.2.60", mask: "255.255.255.0", gateway: "192.0.2.1",
                                               dhcp: false))
        XCTAssertTrue(interfaces.datagrams.isEmpty)
    }

    /// A new search clears the device chosen and every field filled from it.
    func testANewSearchClearsTheChoice() async {
        let interfaces = Interfaces([en0])
        let app = makeApp(Wire(), found: [foundReply(device)], interfaces: interfaces)
        app.pos.refreshLocalIP()
        app.pos.localInterfaceID = en0.id
        let search = app.pos.autoIP
        await search.search()
        XCTAssertEqual(search.devices, [device])
        XCTAssertEqual(interfaces.datagrams.last?.interface, en0)
        search.selection = device.id
        XCTAssertEqual(search.ip, "192.0.2.50")
        await search.search()
        XCTAssertEqual(search.devices, [device], "the same printer answered again")
        XCTAssertNil(search.selection)
        XCTAssertEqual([search.ip, search.mask, search.gateway], ["", "", ""])
        XCTAssertNil(search.prepareSave())
    }

    /// Test Print goes to the address typed when it is clicked, in its canonical form.
    func testAutoIPTestPrintUsesTheAddressOfTheClick() async throws {
        let wire = Wire(), app = makeApp(wire)
        let search = app.pos.autoIP
        search.ip = "127.000.000.001"
        let operation = try XCTUnwrap(search.prepareTestPrint(chinese: false))
        search.ip = "127.0.0.2"
        _ = await app.pos.run(operation)
        XCTAssertEqual(wire.posTargets.map(Wire.label), ["net 127.0.0.1:9100"])
    }

    /// Home's Find is refused when the chosen interface has gone, instead of broadcasting
    /// unbound; with it present it uses that interface.
    func testHomeFindUsesTheChosenInterface() async {
        let interfaces = Interfaces([en0])
        let app = makeApp(Wire(), tool: nil, found: [foundReply(device)], interfaces: interfaces)
        app.pos.refreshLocalIP()
        app.pos.localInterfaceID = en0.id
        await app.home.find()
        XCTAssertEqual(interfaces.datagrams.map(\.interface), [en0])
        interfaces.list = []
        await app.home.find()
        XCTAssertEqual(interfaces.datagrams.count, 1)
        XCTAssertEqual(app.home.status?.failed, true)
    }

    // MARK: Credentials

    private func net(_ wire: Wire) -> AppModel {
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        return app
    }

    private func logged(_ app: AppModel, _ text: String) async -> Bool {
        _ = await drain(app.log)
        let bytes = Data(text.utf8)
        return app.log.entries.contains { $0.bytes.range(of: bytes) != nil || ($0.note ?? "").contains(text) }
    }

    /// Wi-Fi Set, Set All and the Bluetooth PIN: the key is hidden in the confirmation and
    /// only a length and a marker reach the log.
    func testCredentialPayloadsStayOutOfTheLog() async throws {
        let wire = Wire(), app = net(wire)
        app.pos.settings.net.ssid = "Shop"
        app.pos.settings.net.key = "secret123"
        var bluetooth = BluetoothSettings()
        bluetooth.pin = "secret123"
        for operation in [app.pos.prepareWiFi(), app.pos.prepareSetAll(), app.pos.prepareBluetooth(bluetooth)] {
            let operation = try XCTUnwrap(operation)
            XCTAssertFalse(operation.confirmationDetail?.contains("secret123") ?? false)
            let sent = await app.pos.run(operation)
            XCTAssertTrue(sent, app.pos.status)
        }
        let leaked = await logged(app, "secret123")
        XCTAssertFalse(leaked, app.log.exportText())
        XCTAssertEqual(app.log.entries.filter { ($0.note ?? "").contains("not shown") }.count, 3)
        XCTAssertEqual(wire.writes.count, 3)
    }

    /// On a port POS keeps open between sends the sensitive write is hidden too, and the
    /// next ordinary write is logged again.
    func testAReusedPortHidesOnlyTheSensitiveWrite() async throws {
        let wire = Wire(), app = makeApp(wire)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        app.setKind(.usb)
        // Let the port close the selection change queued run first.
        for _ in 0..<5 { await Task.yield() }
        await app.dispatch.closePOSPort()
        await app.pos.send(Data("before".utf8))
        app.pos.settings.net.key = "secret123"
        let wifi = try XCTUnwrap(app.pos.prepareWiFi())
        _ = await app.pos.run(wifi)
        await app.pos.send(Data("after".utf8))
        XCTAssertEqual(wire.posTargets.count, 1, "one held port")
        let leaked = await logged(app, "secret123")
        XCTAssertFalse(leaked, app.log.exportText())
        let before = await logged(app, "before")
        let after = await logged(app, "after")
        XCTAssertTrue(before && after, app.log.exportText())
    }

    /// The queuing ticket's confirmation shows every value stored.
    func testQueuingConfirmationShowsEveryValue() throws {
        let app = net(Wire())
        var ticket = QueuingTicket()
        ticket.initialValue = 7
        ticket.copies = 2
        ticket.text = "NEXT"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        ticket.date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 12)))
        let detail = try XCTUnwrap(app.pos.prepareQueuing(ticket, calendar: calendar)?.confirmationDetail)
        for part in ["Initial Value: 7", "Date: 2026-03-04", "Copies: 2", "Text: NEXT"] {
            XCTAssertTrue(detail.contains(part), detail)
        }
    }

    // MARK: Console

    /// A connected console stays on the printer it connected to: it says so when the bar
    /// resolves elsewhere, its confirmation names that printer and the bytes go there.
    func testTheConsoleStaysOnItsPrinterAndSaysSo() async throws {
        let wire = Wire(), app = makeApp(wire)
        app.detect.apply([printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.setKind(.usb)
        await app.connectConsole()
        XCTAssertNotNil(app.consoleLease)
        XCTAssertFalse(app.consoleElsewhere)
        app.detect.apply([printerA, printerB])
        XCTAssertEqual(app.resolveUSB(), printerA)
        XCTAssertTrue(app.consoleElsewhere)
        let write = try XCTUnwrap(app.prepareConsoleSend(Data([0x55])))
        XCTAssertEqual(write.confirmationDestination, app.consolePrinter)
        XCTAssertTrue(write.confirmationDestination?.contains("POS-80 B") == true, write.confirmationDestination ?? "")
        await app.runConsole(write)
        await app.disconnectConsole()
        XCTAssertEqual(wire.writes, ["usb 01200000/0#12 55"])
    }

    /// A console permit is bound to its connection's transport: a transport from an earlier
    /// connection cannot use it.
    func testAConsolePermitOnlyFitsItsConnection() async throws {
        let wire = Wire(), app = makeApp(wire), barrier = Barrier()
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        app.setKind(.usb)
        await app.connectConsole()
        let stale = try XCTUnwrap(app.connection.transport)
        await app.disconnectConsole()
        await app.connectConsole()
        wire.writeHook = { _, data in if data == Data([0x66]) { await barrier.wait() } }
        let write = try XCTUnwrap(app.prepareConsoleSend(Data([0x66])))
        let run = Task { await app.runConsole(write) }
        let writing = await eventually { barrier.entered }
        XCTAssertTrue(writing)
        do {
            try await stale.write(Data([0x66]), options: .default)
            XCTFail("the earlier transport wrote")
        } catch {}
        barrier.release()
        await run.value
        await app.disconnectConsole()
        XCTAssertEqual(wire.writes.count, 1, "\(wire.writes)")
    }
}
