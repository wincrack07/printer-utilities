import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// Accepted operations: their destination, bytes and confirmation are fixed when accepted,
/// and every write passes the dispatch's single check.
@MainActor
final class OperationTests: XCTestCase {
    private let echo = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])

    private func g80App(_ wire: Wire) -> AppModel {
        let app = makeApp(wire, tool: .g80)
        let echo = self.echo
        wire.respond = { data in data == G80.live ? echo : nil }
        app.detect.apply([printerA, printerB])
        app.selectUSB(printerA.id)
        return app
    }

    // MARK: Teardown (finding 5)

    /// Closing the window refuses a Set New IP and an Auto Set IP Test Print already
    /// waiting in the POS link's queue.
    func testWindowCloseRefusesQueuedSetNewIPAndTestPrint() async throws {
        let wire = Wire(), signal = Signal(), first = OnceFlag()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.newIP = "127.0.0.2"
        wire.openHook = { _ in if first.take() { await signal.wait() } }
        let send = Task { await app.pos.send(Data([0x11])) }
        _ = await eventually { !wire.posTargets.isEmpty }
        let setIP = try XCTUnwrap(app.pos.prepareNewIP())
        let admin = Task { await app.pos.setNewIP(setIP, ignoreSubnet: true) }
        let test = Task { await app.pos.autoIPTestPrint(ip: "127.0.0.9", chinese: false) }
        _ = await eventually { await app.dispatch.posQueuedCalls >= 3 }
        app.windowClosed()
        await signal.fire()
        await app.windowLifecycleSettled()
        _ = await send.value
        await admin.value
        await test.value
        XCTAssertFalse(wire.events.contains { $0.contains(":4000") }, "\(wire.events)")
        XCTAssertFalse(wire.events.contains { $0.contains("127.0.0.9") }, "\(wire.events)")
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.1")
    }

    // MARK: Printer-derived values (finding 6)

    /// The Wi-Fi name and password belong to the printer they were read from or typed for.
    func testWirelessFieldsAreClearedWhenThePrinterChanges() {
        let app = g80App(Wire())
        app.g80.wireless[.name] = "Cafe"
        app.g80.wireless[.password] = "secret"
        app.selectUSB(printerB.id)
        XCTAssertTrue(app.g80.wireless.isEmpty)
    }

    /// A Wi-Fi name read from A that arrives after B was selected is dropped.
    func testLateWirelessReplyIsDropped() async throws {
        let wire = Wire(), signal = Signal()
        let app = g80App(wire)
        let echo = self.echo
        wire.respond = { data in
            if data == G80.live { return echo }
            if data == Wireless.name.read { return Data(count: 8) + Data("CAFE-A".utf8) + Data(count: 10) }
            return nil
        }
        wire.openHook = { label in if label.hasPrefix("usb 011") { await signal.wait() } }
        app.g80.readWireless(.name)
        _ = await eventually { wire.deviceTargets.count == 1 }
        app.detect.apply([printerB])
        await signal.fire()
        _ = await eventually { !app.g80.busy }
        XCTAssertNil(app.g80.wireless[.name])
    }

    // MARK: Stable identity (findings 4 and 7)

    /// Listing the same attach again keeps an accepted G80 operation valid.
    func testRediscoveryOfTheSamePrinterKeepsAG80Operation() async throws {
        let wire = Wire()
        let app = g80App(wire)
        let operation = try XCTUnwrap(app.g80.prepare(.send([G80.line])))
        app.detect.apply([printerA, printerB])
        app.detect.apply([printerB, printerA])
        app.g80.run(operation)
        _ = await eventually { !app.g80.busy }
        XCTAssertEqual(wire.writes.last, "usb 01100000/0#11 0A", "\(wire.events)")
    }

    // MARK: Confirmations (finding 9)

    /// Write selected shows every value it sends, and the DIP detail the switches too.
    func testWriteSelectedConfirmationListsTheBatchValues() throws {
        let app = g80App(Wire())
        var profile = Parameters()
        profile.ip = "127.0.0.9"
        profile.gateway = "127.0.0.1"
        profile.mac = "00:47:50:11:22:33"
        for field in Parameter.choices { profile.indices[field] = 0 }
        try app.g80.loadProfile(profile.profile())
        app.g80.form.selected = [.ip, .gateway, .density]
        app.g80.form.indices[.dip] = 0
        app.g80.form.dip.baud = 1
        app.g80.form.dip.checked = 0b0000_0001
        let operation = try XCTUnwrap(app.g80.prepareWriteSelected())
        let detail = try XCTUnwrap(operation.confirmationDetail)
        XCTAssertTrue(detail.contains("IP: 127.0.0.9"), detail)
        XCTAssertTrue(detail.contains("Gateway: 127.0.0.1"), detail)
        XCTAssertTrue(detail.contains("Density: "), detail)
        XCTAssertTrue(detail.contains("9600"), detail)
        XCTAssertTrue(detail.contains("Cutter: Disabled"), detail)
        XCTAssertTrue(detail.contains("Beeper: Disabled"), detail)

        let dip = try XCTUnwrap(app.g80.prepareWrite(.bits))
        XCTAssertEqual(dip.confirmationDetail,
                       "Software DIP: 9600 · Cutter: Disabled · Beeper: Disabled · Density: Normal · Prohibit Chinese: No · Characters: 48 · Drawer: Open only")
    }

    /// DHCP Open and Close show the fixed fallback network both commands carry.
    func testDHCPConfirmationShowsTheFallbackNetwork() throws {
        let app = makeApp(Wire())
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        for enabled in [true, false] {
            let operation = try XCTUnwrap(app.pos.prepareDHCP(enabled: enabled))
            XCTAssertEqual(operation.confirmationDetail, "Fallback: 192.168.123.100 · 255.255.255.0 · 192.168.123.1")
        }
    }

    /// No confirmation shows a Wi-Fi key or password, while the bytes still carry it.
    func testConfirmationsRedactCredentials() throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.settings.net.command = "AT+LAP=OCPP-C581,secret123,192.168.2.1"
        let command = try XCTUnwrap(app.pos.prepareWiFiCommand())
        let detail = try XCTUnwrap(command.confirmationDetail)
        XCTAssertFalse(detail.contains("secret123"), detail)
        XCTAssertTrue(detail.contains("OCPP-C581"), detail)
        guard case .pos(let payload) = command.command else { return XCTFail() }
        XCTAssertNotNil(payload.steps.first?.data.range(of: Data("secret123".utf8)))
        XCTAssertEqual(POSAppModel.redacted(wifiCommand: "AT+SIP=1,192.168.2.106"), "AT+SIP=1,192.168.2.106")
        XCTAssertFalse(POSAppModel.redacted(wifiCommand: "AT+WSKEY=WPA2PSK,AES,pass1").contains("pass1"))

        let g80 = g80App(wire)
        g80.g80.wireless[.password] = "secret456"
        let password = try XCTUnwrap(g80.g80.prepareWireless(.password))
        XCTAssertEqual(password.confirmationDetail, G80Command.redacted)
        XCTAssertTrue(password.sensitive, "kept out of the traffic log")
    }

    /// kc2 is checked before the confirmation opens; the confirmation shows the value sent.
    func testGraphicKeyCodesAreValidatedBeforeConfirming() throws {
        let app = makeApp(Wire())
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        XCTAssertNil(app.pos.prepareGraphic(kc1: 32, kc2: 300) { [POSStep(try POSLogo.gsLClear(kc1: $0, kc2: $1))] })
        XCTAssertEqual(app.pos.status, "kc2 must be between 0 and 255.")
        let operation = try XCTUnwrap(app.pos.prepareGraphic(kc1: 32, kc2: 255) { [POSStep(try POSLogo.gsLClear(kc1: $0, kc2: $1))] })
        XCTAssertEqual(operation.confirmationDetail, "kc1 32 · kc2 255")
    }

    // MARK: Enforcement

    /// The console's transport writes only with a permit the dispatch issues for an accepted
    /// console operation: writing to the connection directly sends nothing.
    func testConsoleTransportRefusesWritesWithoutAnOperation() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        await app.connectConsole()
        XCTAssertNotNil(app.connection.transport)
        await app.connection.write(Data([0x09]), connection: app.connection.connectionID)
        XCTAssertTrue(wire.writes.isEmpty, "\(wire.writes)")
        let operation = try XCTUnwrap(app.prepareConsoleSend(Data([0x0A])))
        await app.runConsole(operation)
        XCTAssertEqual(wire.writes, ["net 127.0.0.1:9100 0A"])
        await app.disconnectConsole()
    }

    /// An operation accepted before the window closed is refused after it reopens.
    func testAnOperationFromAnEarlierWindowSessionIsRefused() async throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        let operation = try XCTUnwrap(app.pos.prepare(Data([0x0A])))
        app.windowClosed()
        app.windowOpened()
        await app.windowLifecycleSettled()
        let sent = await app.pos.run(operation)
        XCTAssertFalse(sent)
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")
    }
}
