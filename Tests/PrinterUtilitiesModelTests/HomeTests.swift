import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// A G80 that answers the probe and Home's reads from its state, and applies the Home
/// writes it recognizes, so read-back sees them.
final class ScriptedG80: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Parameter: [UInt8]] = [
        .ip: [192, 0, 2, 50], .gateway: [192, 0, 2, 1], .page: [16], .density: [5], .width: [0], .dip: [0],
        // 9600 baud; beeper on, cutter on, Chinese allowed.
        .bits: [189], .beep: [1, 3, 2],
    ]
    /// When true, writes are acknowledged but not applied.
    var ignoresWrites = false
    static let echo = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])

    subscript(field: Parameter) -> [UInt8] {
        get { lock.withLock { values[field] ?? [] } }
        set { lock.withLock { values[field] = newValue } }
    }

    func respond(_ data: Data) -> Data? {
        if data == G80.live { return Self.echo }
        if let field = Parameter.allCases.first(where: { $0.read == data }) {
            return Data(repeating: 0, count: 6) + field.key + Data(self[field])
        }
        guard !lock.withLock({ ignoresWrites }) else { return nil }
        for index in Parameter.width.options.indices where (try? Parameter.width.setting(index)) == data {
            self[.width] = [UInt8(index)]
        }
        if data.count == 11, data.prefix(4) == Data([0x1F, 0x1B, 0x1F, 0xA1]) { self[.bits] = [data[10]] }
        if data.count == 11, data.prefix(7) == Data([0x1F, 0x1B, 0x1F, 0x91, 0, 0x49, 0x50]) { self[.ip] = Array(data.suffix(4)) }
        return nil
    }
}

/// Home: every job per family is an existing command, confirmed with its value, refused for
/// another printer, and hidden when the family has no command for it.
@MainActor
final class HomeTests: XCTestCase {
    private let g80USB = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-001", product: "GP-G80",
                                    locationID: 0x0140_0000, interfaceNumber: 0, sessionID: 21)

    private func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined(separator: " ") }

    /// The bytes written, without G80's communication probe.
    private func sent(_ wire: Wire) -> [String] {
        wire.writes.compactMap { event in
            let parts = event.split(separator: " ", maxSplits: 2)
            return parts.count == 3 ? String(parts[2]) : nil
        }.filter { $0 != hex(G80.live) }
    }

    /// Home on a G80 over USB, with its settings read.
    private func g80Home(_ wire: Wire, printer: ScriptedG80 = ScriptedG80(), read: Bool = true) async -> AppModel {
        let app = makeApp(wire, tool: nil)
        wire.respond = { printer.respond($0) }
        app.detect.apply([g80USB, printerA])
        app.selectUSB(g80USB.id)
        if read {
            await app.home.readSettings()
            XCTAssertNil(app.home.status)
        }
        return app
    }

    /// Home on a generic printer over USB.
    private func posHome(_ wire: Wire, model: PrinterModel = .pos80) -> AppModel {
        let app = makeApp(wire, tool: nil)
        app.pos.settings.model = model
        app.detect.apply([printerA, printerB])
        app.selectUSB(printerA.id)
        return app
    }

    private func packets(_ home: HomeOperation?) throws -> [Data] {
        switch try XCTUnwrap(home).operation.command {
        case .g80(.labeled(let packets, _)), .g80(.send(let packets, _)): return packets
        case .pos(let payload): return payload.steps.map(\.data)
        default: XCTFail("unexpected command"); return []
        }
    }

    // MARK: Launch and navigation

    func testHomeIsShownFirstAndSendsNothing() async {
        let wire = Wire()
        let app = makeApp(wire, tool: nil)
        app.detect.apply([g80USB])
        XCTAssertTrue(app.showsHome)
        XCTAssertEqual(app.home.printer?.name, "GP-G80")
        XCTAssertEqual(app.home.family, .g80, "the tool suggestion decides")
        XCTAssertEqual(app.detect.tool, .g80, "Advanced keeps the suggested tool")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(wire.events.isEmpty, "\(wire.events)")
        XCTAssertNil(app.home.current)
    }

    func testAToolFlagOpensAdvancedAndChoosingHomeKeepsTheTool() {
        let app = makeApp(Wire(), tool: .pos)
        XCTAssertFalse(app.showsHome)
        XCTAssertTrue(app.showHome())
        XCTAssertEqual(app.detect.tool, .pos)
        XCTAssertTrue(app.showG80Tab(2))
        XCTAssertFalse(app.showsHome)
        XCTAssertEqual(app.tab, 2)
    }

    func testFlashingPinsG80AndRefusesHome() async throws {
        let wire = Wire(), signal = Signal()
        let app = makeApp(wire, tool: .g80)
        let bootloader = HIDPrinter(vendorID: 0x28E9, productID: 0x028B, locationID: 0x0130_0000, product: "GD32 IAP",
                                    usagePage: nil, usage: nil, inputSize: 65, outputSize: 65, registryEntryID: 77)
        app.dispatch.hidDiscover = { [bootloader] }
        app.dispatch.hidTransport = { (_: HIDPrinter) in FakeTransport(label: "hid", wire: wire) }
        app.showG80Tab(4)
        // A POS send holds the gate, so the flash waits, pinned, and can still be cancelled.
        wire.openHook = { label in if label.hasPrefix("net 10.0.0.5") { await signal.wait() } }
        app.updateSettings { $0.port = .net; $0.printerIP = "10.0.0.5" }
        Task { _ = await app.pos.send(Data([0x0A])) }
        _ = await eventually { app.gate.isBusy }
        XCTAssertTrue(app.g80.flash(try Firmware(binary: Data(repeating: 0xAA, count: 124)), to: bootloader))
        XCTAssertFalse(app.showHome())
        XCTAssertFalse(app.showsHome)
        app.g80.cancel()
        _ = await eventually { !app.g80.flashing }
        await signal.fire()
        XCTAssertTrue(app.showHome())
    }

    // MARK: Which family

    func testUnknownPrinterIsAskedOnceAndRemembered() throws {
        let defaults = temporaryDefaults()
        let app = makeApp(Wire(), tool: nil, defaults: defaults)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        XCTAssertEqual(app.home.printer?.kind, .tcp)
        XCTAssertNil(app.home.family, "a network printer has no descriptors: Home asks")
        XCTAssertTrue(app.home.jobs.isEmpty, "nothing is offered until the user answers")
        app.home.setFamily(.g80)
        XCTAssertEqual(app.home.family, .g80)

        // Launched again on that printer.
        let url = temporarySettingsURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try iniData(port: .net, ip: "127.0.0.1").write(to: url)
        let again = makeApp(Wire(), tool: nil, defaults: defaults, settingsURL: url)
        XCTAssertEqual(again.home.family, .g80, "remembered for that printer")
        again.updateSettings { $0.printerIP = "127.0.0.2" }
        XCTAssertNil(again.home.family, "another printer is asked again")
    }

    func testAChoiceOverridesTheSuggestion() {
        let app = makeApp(Wire(), tool: nil)
        app.detect.apply([printerA])
        XCTAssertEqual(app.home.family, .pos)
        app.home.setFamily(.g80)
        XCTAssertEqual(app.home.family, .g80)
    }

    // MARK: What each family offers

    func testControlsWithoutACommandAreNotOffered() {
        let g80 = HomeControl.offered(for: .g80, model: .pos80)
        XCTAssertFalse(g80.contains(.dhcp), "G80's DHCP modes have no documented meaning")
        let pos80 = HomeControl.offered(for: .pos, model: .pos80)
        for control in [HomeControl.chineseMode, .autoCut, .beeper] { XCTAssertFalse(pos80.contains(control), "\(control)") }
        XCTAssertTrue(HomeControl.offered(for: .pos, model: .pos76).contains(.beeper), "the P76 buzzer")
        XCTAssertEqual(Set(g80.map(\.job)), Set(HomeJob.allCases))
        XCTAssertEqual(Set(pos80.map(\.job)), Set(HomeJob.allCases))

        let wire = Wire()
        let app = posHome(wire)
        XCTAssertNil(app.home.prepare(.chineseMode(false)))
        XCTAssertEqual(app.home.messages[.characters]?.text, "This printer has no command for this.")
        XCTAssertNil(app.home.prepare(.autoCut(true)))
        XCTAssertNil(app.home.prepare(.beeper(false)))
        XCTAssertTrue(wire.events.isEmpty)
    }

    func testCharacterSetsExistInBothToolsAndOnTheMac() throws {
        for set in HomeCharacterSet.all {
            XCTAssertTrue(CodePage.all.contains { $0.id == set.codePage }, set.id)
            XCTAssertTrue(PrinterCodePage.all.contains { $0.number == set.codePage }, set.id)
            XCTAssertNotNil(PrinterTextEncoding.windowsCodePage(set.windowsCodePage), set.id)
        }
        let spanish = try XCTUnwrap(HomeCharacterSet.all.first)
        let sample = try HomeSample.text(for: spanish)
        XCTAssertTrue(sample.contains("¿Añadió el pingüino azúcar al café? ¡Sí!"))
        XCTAssertFalse(sample.contains("?Añadió"), "Windows-1252 prints every Spanish character")
    }

    // MARK: G80 bytes

    func testG80JobsSendTheG80UtilityBytes() async throws {
        let wire = Wire()
        let app = await g80Home(wire)
        let home = app.home
        let spanish = HomeCharacterSet.all[0]
        var read = DIP(189)

        var values = Parameters()
        values.ip = "192.0.2.60"
        values.gateway = "192.0.2.1"
        let address = [try values.write(.ip), try values.write(.gateway)]
        XCTAssertEqual(try packets(home.prepare(.address(ip: "192.0.2.60", mask: "", gateway: "192.0.2.1"))), address)
        read.checked &= ~UInt8(2)
        XCTAssertEqual(try packets(home.prepare(.beeper(false))), [try read.packet()], "G097 beeper off")
        read = DIP(189)
        read.checked |= 8
        XCTAssertEqual(try packets(home.prepare(.chineseMode(false))), [try read.packet()], "G099 prohibit Chinese")
        read = DIP(189)
        read.checked |= 1
        XCTAssertEqual(try packets(home.prepare(.autoCut(false))), [try read.packet()], "G096 cutter disabled")
        XCTAssertEqual(try packets(home.prepare(.cutBeep(false))),
                       [try CutBeep(enabled: 0, count: 3, duration: 2).packet()], "G076 keeps count and duration")
        let page = try XCTUnwrap(CodePage.all.first { $0.id == 16 })
        XCTAssertEqual(try packets(home.prepare(.characterSet(spanish))), [page.setting])
        XCTAssertEqual(try packets(home.prepare(.printSample(spanish))),
                       [try G80.transfer(HomeSample.text(for: spanish), hex: false, encoding: .windows1252)])
        XCTAssertEqual(try packets(home.prepare(.paperWidth(1))), [try Parameter.width.setting(1)])
        XCTAssertEqual(try packets(home.prepare(.density(7))), [try Parameter.density.setting(6)])
        XCTAssertEqual(try packets(home.prepare(.testPage)), [PrinterTest.short.packet])
        XCTAssertEqual(try packets(home.prepare(.drawer)), [PrinterTest.drawer.packet])
        guard case .g80(.cuts("1"))? = home.prepare(.cut)?.operation.command else { return XCTFail("G132 one cut") }

        // The wire carries exactly those bytes.
        let before = sent(wire).count
        await home.send(.cut)
        await home.send(.drawer)
        XCTAssertEqual(Array(sent(wire).dropFirst(before)), [hex(G80.cut), hex(PrinterTest.drawer.packet)])
    }

    func testG80SwitchesNeedTheirSettingsRead() async {
        let wire = Wire()
        let app = await g80Home(wire, read: false)
        XCTAssertNil(app.home.prepare(.beeper(false)))
        XCTAssertEqual(app.home.messages[.beep]?.text, "Read the printer's settings first.")
        XCTAssertNil(app.home.prepare(.cutBeep(true)))
        XCTAssertTrue(sent(wire).isEmpty)
    }

    func testG80ReadShowsValuesWithoutTouchingTheParameterForm() async {
        let wire = Wire()
        let app = await g80Home(wire)
        let form = app.g80.form
        XCTAssertEqual(app.home.value(.address), "192.0.2.50")
        XCTAssertEqual(app.home.value(.characterSet), "Spanish / Western Europe")
        XCTAssertEqual(app.home.value(.paperWidth), "58 mm")
        XCTAssertEqual(app.home.value(.density), "5")
        XCTAssertEqual(app.home.value(.beeper), "On")
        XCTAssertEqual(app.home.value(.chineseMode), "On")
        XCTAssertEqual(app.home.value(.autoCut), "On")
        XCTAssertEqual(app.home.value(.cutBeep), "On")
        XCTAssertEqual(app.g80.form, form, "Parameter Setting keeps its own values and checkboxes")
        XCTAssertEqual(Set(Parameter.allCases.filter { $0.read != G80.live }.compactMap { field in
            sent(wire).contains(hex(field.read)) ? field : nil
        }), HomeCommands.readAll.union([.bits]), "only G80's read commands were sent")

        app.selectUSB(printerA.id)
        XCTAssertNil(app.home.value(.address), "values belong to the printer they were read from")
    }

    // MARK: What a row shows

    /// Before Read, a G80 setting shows no value and no change; after it, the value read is
    /// selected and Set appears only for a different choice.
    func testG80RowsWaitForTheReadThenShowTheValue() async throws {
        let wire = Wire(), printer = ScriptedG80()
        let app = await g80Home(wire, printer: printer, read: false)
        let home = app.home
        let readable: [HomeControl] = [.beeper, .cutBeep, .chineseMode, .autoCut, .characterSet, .paperWidth, .density]
        for control in readable {
            XCTAssertTrue(home.awaitsRead(control), "\(control)")
            XCTAssertNil(home.request(control), "\(control) shows no value before the read")
            XCTAssertFalse(home.pending(control), "\(control)")
        }
        XCTAssertNil(home.characterSetChoice)
        XCTAssertNil(home.widthChoice)
        XCTAssertNil(home.densityChoice)
        XCTAssertEqual(home.sampleCharacterSet, HomeCharacterSet.all[0])
        XCTAssertFalse(home.awaitsRead(.address), "an address is typed, never read first")
        home.form.density = 9
        XCTAssertFalse(home.pending(.density), "nothing to change before the value is known")
        home.form.density = nil

        await home.readSettings()
        for control in readable {
            XCTAssertFalse(home.awaitsRead(control), "\(control)")
            XCTAssertNotNil(home.request(control), "\(control)")
            XCTAssertEqual(home.request(control), home.known(control), "\(control) shows the value read")
            XCTAssertFalse(home.pending(control), "\(control)")
        }
        XCTAssertEqual(home.request(.density), .density(5))
        XCTAssertEqual(home.request(.paperWidth), .paperWidth(0))
        XCTAssertEqual(home.request(.beeper), .beeper(true))

        home.form.switches[.beeper] = true
        XCTAssertFalse(home.pending(.beeper), "choosing the value it already has is no change")
        home.form.switches[.beeper] = false
        XCTAssertTrue(home.pending(.beeper))
        home.form.density = 7
        XCTAssertTrue(home.pending(.density))

        // After Set, the printer reports the new value: no change is left.
        home.form.widthIndex = 1
        await home.run(try XCTUnwrap(home.prepare(try XCTUnwrap(home.request(.paperWidth)))))
        XCTAssertEqual(home.messageSources[.paper], .paperWidth)
        XCTAssertFalse(home.pending(.paperWidth))
        await home.run(try XCTUnwrap(home.prepare(try XCTUnwrap(home.request(.beeper)))))
        XCTAssertEqual(home.messages[.beep], .success("Saved. The printer reports Off."))
        XCTAssertEqual(home.messageSources[.beep], .beeper, "the result shows under the row that was used")
        XCTAssertFalse(home.pending(.beeper))
    }

    /// The read address and gateway fill the new address; Change address is enabled only
    /// for a valid, different one.
    func testG80AddressChangeIsPendingOnlyWhenItDiffers() async {
        let wire = Wire()
        let app = await g80Home(wire, read: false)
        let home = app.home
        XCTAssertFalse(home.pending(.address))
        home.form.ip = "192.0.2.70"
        XCTAssertFalse(home.pending(.address), "no gateway yet")
        home.form.gateway = "192.0.2.1"
        XCTAssertTrue(home.pending(.address))
        home.form = HomeForm()

        await home.readSettings()
        XCTAssertEqual(home.form.ip, "192.0.2.50")
        XCTAssertFalse(home.pending(.address), "the read address is no change")
        home.form.ip = "192.0.2.070"
        XCTAssertTrue(home.pending(.address))
        home.form.ip = "192.0.2.50"
        home.form.gateway = "192.0.2.254"
        XCTAssertTrue(home.pending(.address))
        home.form.gateway = "192.0.2"
        XCTAssertFalse(home.pending(.address), "an invalid address cannot be sent")
    }

    /// A POS printer reports nothing: nothing is selected until chosen, and what was sent
    /// stays shown as its value.
    func testPOSRowsStartEmptyAndKeepWhatWasSent() async throws {
        let wire = Wire()
        let app = posHome(wire)
        let home = app.home
        for control in [HomeControl.cutBeep, .characterSet, .paperWidth, .density, .dhcp] {
            XCTAssertFalse(home.awaitsRead(control), "\(control)")
            XCTAssertNil(home.request(control), "\(control)")
            XCTAssertFalse(home.pending(control), "\(control)")
        }
        home.form.density = 3
        XCTAssertTrue(home.pending(.density))
        await home.run(try XCTUnwrap(home.prepare(try XCTUnwrap(home.request(.density)))))
        XCTAssertEqual(home.messages[.paper], .success("Sent. This printer cannot report the setting back."))
        XCTAssertEqual(home.messageSources[.paper], .density)
        XCTAssertEqual(home.known(.density), .density(3))
        XCTAssertFalse(home.pending(.density), "what was sent is no longer a change")
        home.form.density = 4
        XCTAssertTrue(home.pending(.density))

        app.selectUSB(printerB.id)
        XCTAssertNil(home.known(.density), "what was sent belongs to the printer it went to")
        XCTAssertNil(home.request(.density))
    }

    /// Test actions report at the bottom of their card, and a success can be dismissed.
    func testTestActionsReportOnTheirCard() async {
        let wire = Wire()
        let app = posHome(wire)
        await app.home.send(.cut)
        let message = HomeMessage.success("Sent.")
        XCTAssertEqual(app.home.messages[.test], message)
        XCTAssertEqual(app.home.messageSources[.test], .cut)
        app.home.dismiss(.success("Other"), for: .test)
        XCTAssertEqual(app.home.messages[.test], message, "only the message shown is dismissed")
        app.home.dismiss(message, for: .test)
        XCTAssertNil(app.home.messages[.test])
    }

    // MARK: POS bytes

    func testPOSJobsSendThePOSPrinterTestBytes() async throws {
        let wire = Wire()
        let app = posHome(wire, model: .pos76)
        let home = app.home
        let spanish = HomeCharacterSet.all[0]
        var net = NetSettings()
        net.ip = "192.0.2.60"
        net.mask = "255.255.255.0"
        net.gateway = "192.0.2.1"
        XCTAssertEqual(try packets(home.prepare(.address(ip: "192.0.2.60", mask: "255.255.255.0", gateway: "192.0.2.1"))),
                       [try net.setAddressCommand()])
        XCTAssertEqual(try packets(home.prepare(.dhcp(true))), [POSCommand.dhcp(enabled: true)])
        XCTAssertEqual(try packets(home.prepare(.dhcp(false))), [POSCommand.dhcp(enabled: false)])
        XCTAssertEqual(try packets(home.prepare(.beeper(false))), [POSCommand.buzzer(on: false)])
        XCTAssertEqual(try packets(home.prepare(.cutBeep(true))), [POSCommand.cutWithBeep(on: true)])
        let page = try XCTUnwrap(PrinterCodePage.all.first { $0.number == 16 })
        XCTAssertEqual(try packets(home.prepare(.characterSet(spanish))), [POSCommand.setPrinterCodePage(page)])
        let payload = try ContentBuffer(text: HomeSample.text(for: spanish)).payload(encoding: .windows1252)
        XCTAssertEqual(try packets(home.prepare(.printSample(spanish))),
                       try PrintJobBuilder.job(payload: payload, copies: 1, numbered: false, timestamp: nil,
                                               encoding: .windows1252))
        XCTAssertEqual(try packets(home.prepare(.paperWidth(7))), [try POSCommand.paperWidth(index: 7)])
        XCTAssertEqual(try packets(home.prepare(.density(3))), [try POSCommand.density(level: 3)])
        XCTAssertEqual(try packets(home.prepare(.testPage)), [POSCommand.selfTest])
        XCTAssertEqual(try packets(home.prepare(.cut)), [POSCommand.cutPaper])
        XCTAssertEqual(try packets(home.prepare(.drawer)), [POSCommand.openCashDrawer])

        await home.send(.testPage)
        await home.send(.drawer)
        XCTAssertEqual(sent(wire), [hex(POSCommand.selfTest), hex(POSCommand.openCashDrawer)])
        XCTAssertEqual(home.messages[.test]?.text, "Sent.")
    }

    // MARK: Confirmations

    func testConfirmationsNameTheValueAndThePrinter() async throws {
        let app = await g80Home(Wire())
        let width = try XCTUnwrap(app.home.prepare(.paperWidth(1)))
        XCTAssertEqual(width.confirmationDetail, "Paper width: 80 mm")
        XCTAssertEqual(width.confirmationDestination, "GP-G80 · G80-001 · USB")
        XCTAssertEqual(app.home.prepare(.beeper(false))?.confirmationDetail.map { String($0.prefix(23)) },
                       "Beeper: Off\nBaud: 9600\n")
        XCTAssertEqual(app.home.prepare(.characterSet(HomeCharacterSet.all[0]))?.confirmationDetail,
                       "Character set: Spanish / Western Europe")
        XCTAssertEqual(app.home.prepare(.address(ip: "192.0.2.60", mask: "", gateway: "192.0.2.1"))?.confirmationDetail,
                       "IP Address: 192.0.2.60\nGateway: 192.0.2.1\nAfterwards the printer answers at 192.0.2.60.")

        let pos = posHome(Wire())
        XCTAssertEqual(pos.home.prepare(.density(6))?.confirmationDetail, "Print density: 6")
        XCTAssertEqual(pos.home.prepare(.cutBeep(false))?.confirmationDetail, "Beep on cut: Off")
        let dhcp = try XCTUnwrap(pos.home.prepare(.dhcp(true))?.confirmationDetail)
        XCTAssertTrue(dhcp.hasPrefix("DHCP: On\nFallback: 192.168.123.100 · 255.255.255.0 · 192.168.123.1"), dhcp)
        XCTAssertTrue(dhcp.contains("Use Find"), dhcp)
        XCTAssertEqual(pos.home.prepare(.address(ip: "192.0.2.60", mask: "255.255.255.0", gateway: "192.0.2.1"))?
            .confirmationDetail,
                       "IP Address: 192.0.2.60\nSubnet Mask: 255.255.255.0\nGateway: 192.0.2.1\n"
                       + "Afterwards the printer answers at 192.0.2.60.")
        XCTAssertNil(pos.home.prepare(.address(ip: "192.0.2", mask: "255.255.255.0", gateway: "192.0.2.1")))
        XCTAssertEqual(pos.home.messages[.network]?.text, "“192.0.2” is not a valid IPv4 address.")
    }

    // MARK: The printer changes after acceptance

    func testG80WriteIsRefusedWhenThePrinterChanges() async throws {
        let wire = Wire()
        let app = await g80Home(wire)
        let operation = try XCTUnwrap(app.home.prepare(.paperWidth(1)))
        let before = sent(wire).count
        app.selectUSB(printerA.id)
        await app.home.run(operation)
        XCTAssertEqual(sent(wire).count, before, "nothing was written")
        XCTAssertEqual(app.home.messages[.paper]?.text,
                       "The printer changed before this was sent. Nothing was sent. Try again.")
    }

    func testPOSWriteIsRefusedWhenThePrinterChanges() async throws {
        let wire = Wire()
        let app = posHome(wire)
        let operation = try XCTUnwrap(app.home.prepare(.density(4)))
        app.selectUSB(printerB.id)
        await app.home.run(operation)
        XCTAssertTrue(sent(wire).isEmpty, "\(wire.events)")
        XCTAssertEqual(app.home.messages[.paper]?.failed, true)
    }

    // MARK: After a write

    func testG80WriteIsReadBack() async throws {
        let wire = Wire(), printer = ScriptedG80()
        let app = await g80Home(wire, printer: printer)
        await app.home.run(try XCTUnwrap(app.home.prepare(.paperWidth(1))))
        XCTAssertEqual(app.home.messages[.paper], .success("Saved. The printer reports 80 mm."))
        XCTAssertEqual(app.home.value(.paperWidth), "80 mm")

        await app.home.run(try XCTUnwrap(app.home.prepare(.beeper(false))))
        XCTAssertEqual(app.home.messages[.beep], .success("Saved. The printer reports Off."))

        printer.ignoresWrites = true
        await app.home.run(try XCTUnwrap(app.home.prepare(.paperWidth(0))))
        XCTAssertEqual(app.home.messages[.paper]?.failed, true)
        XCTAssertEqual(app.home.messages[.paper]?.text,
                       "Sent, but the printer still reports 80 mm. Turn it off and on, then read again.")
    }

    func testPOSWriteSaysItWasSentNotThatItWorked() async throws {
        let wire = Wire()
        let app = posHome(wire)
        await app.home.run(try XCTUnwrap(app.home.prepare(.paperWidth(7))))
        XCTAssertEqual(app.home.messages[.paper], .success("Sent. This printer cannot report the setting back."))
    }

    func testANewNetworkAddressIsFollowed() async throws {
        let wire = Wire()
        let app = makeApp(wire, tool: nil)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.home.setFamily(.pos)
        let operation = try XCTUnwrap(app.home.prepare(.address(ip: "127.0.0.2", mask: "255.0.0.0", gateway: "127.0.0.1")))
        XCTAssertNil(operation.readBack)
        await app.home.run(operation)
        XCTAssertTrue(wire.events.contains { $0.hasPrefix("net 127.0.0.1:9100 1F 1B 1F B2") }, "\(wire.events)")
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.2")
        XCTAssertEqual(app.home.messages[.network], .success("Sent. Now using 127.0.0.2."))
        XCTAssertEqual(app.home.family, .pos, "the printer keeps its command set at the new address")
    }

    func testAG80OnTheNetworkIsFollowedToItsNewAddress() async throws {
        let wire = Wire(), printer = ScriptedG80()
        let app = makeApp(wire, tool: nil)
        wire.respond = { printer.respond($0) }
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.home.setFamily(.g80)
        let operation = try XCTUnwrap(app.home.prepare(.address(ip: "127.0.0.3", mask: "", gateway: "127.0.0.1")))
        await app.home.run(operation)
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.3")
        XCTAssertEqual(app.home.messages[.network], .success("Sent. Now using 127.0.0.3."))
    }

    // MARK: Find

    func testFindListsPrintersAndUsesOne() async throws {
        var reply = Data("XP0001FOUND".utf8)
        reply += Data([0, 0x11, 0x22, 0x33, 0x44, 0x55, 0xAA, 0xBB, 127, 0, 0, 7, 255, 255, 255, 0, 127, 0, 0, 1, 0x8C, 0x23, 0])
        let wire = Wire()
        let app = makeApp(wire, tool: nil, found: [reply])
        await app.home.find()
        XCTAssertEqual(app.home.found.map(\.ip.description), ["127.0.0.7"])
        app.home.use(try XCTUnwrap(app.home.found.first))
        XCTAssertEqual(app.detect.kind, .tcp)
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.7")
        XCTAssertTrue(wire.events.isEmpty, "Find writes nothing to a printer")

        let empty = makeApp(Wire(), tool: nil)
        await empty.home.find()
        XCTAssertEqual(empty.home.status?.failed, true)
    }

    // MARK: Errors

    func testErrorsSayWhatToTry() {
        XCTAssertEqual(HomeModel.message(for: OperationRefused.noPrinter),
                       "No printer is selected. Choose one in the bar above.")
        XCTAssertEqual(HomeModel.message(for: Model.Busy()), "Another task is using the printer. Try again when it finishes.")
        XCTAssertTrue(HomeModel.message(for: TransportError.deviceNotFound("x"))
            .hasSuffix("Check that the printer is on and connected, then try again."))
        XCTAssertEqual(HomeModel.message(for: G80Error.reply),
                       "The printer did not answer as expected. Check that the printer type is right.")
    }

    func testNoPrinterMeansNoCards() {
        let app = makeApp(Wire(), tool: nil)
        app.setKind(.usb)
        XCTAssertNil(app.home.printer)
        XCTAssertTrue(app.home.jobs.isEmpty)
    }
}

/// The language picked in Settings.
final class LanguagePreferenceTests: XCTestCase {
    func testChoiceIsStoredAsTheAppsOwnLanguageList() {
        let suite = "PrinterUtilitiesModelTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let preference = LanguagePreference(defaults: defaults)
        XCTAssertEqual(preference.choice, .system)
        preference.choice = .spanish
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["es"])
        XCTAssertEqual(LanguagePreference(defaults: defaults).choice, .spanish)
        preference.choice = .system
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        XCTAssertEqual(preference.choice, .system)
    }

    func testRelaunchIsOfferedOnlyWhenTheLanguageWouldChange() {
        let available = ["Base", "en", "es"]
        XCTAssertEqual(LanguagePreference.resolved(.system, system: ["es-MX", "en-US"], available: available), "es")
        XCTAssertEqual(LanguagePreference.resolved(.system, system: ["fr-FR"], available: available), "en")
        XCTAssertFalse(LanguagePreference.needsRelaunch(.system, running: "es", system: ["es-PA"], available: available))
        XCTAssertTrue(LanguagePreference.needsRelaunch(.english, running: "es", system: ["es-PA"], available: available))
        XCTAssertFalse(LanguagePreference.needsRelaunch(.spanish, running: "es", system: ["en"], available: available))
    }
}
