import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// Home writes only from readings no other write could have changed, follows a new address
/// only once the printer answers there, trusts a remembered family only for a printer it can
/// tell apart, and starts its form over for another printer.
@MainActor
final class HomeSafetyTests: XCTestCase {
    private let g80USB = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-001", product: "GP-G80",
                                    locationID: 0x0140_0000, interfaceNumber: 0, sessionID: 21)
    private let stale = "Settings may have changed since the last read. Read again."

    private func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined(separator: " ") }

    /// The bytes written, without G80's communication probe.
    private func sent(_ wire: Wire) -> [String] {
        wire.writes.compactMap { event in
            let parts = event.split(separator: " ", maxSplits: 2)
            return parts.count == 3 ? String(parts[2]) : nil
        }.filter { $0 != hex(G80.live) }
    }

    private func g80Home(_ wire: Wire, printer: ScriptedG80 = ScriptedG80()) async -> AppModel {
        let app = makeApp(wire, tool: nil)
        wire.respond = { printer.respond($0) }
        app.detect.apply([g80USB, printerA])
        app.selectUSB(g80USB.id)
        await app.home.readSettings()
        XCTAssertNil(app.home.status)
        return app
    }

    private func packets(_ home: HomeOperation?) throws -> [Data] {
        guard case .g80(.labeled(let packets, _)) = try XCTUnwrap(home).operation.command else {
            XCTFail("not a labeled write")
            return []
        }
        return packets
    }

    // MARK: Composite values

    /// G80 Utility changes the baud after Home read 9600: Home's beeper switch would write
    /// 9600 back, so it asks for a new read instead, then writes with the baud read again.
    func testAnotherToolsWriteMakesTheSwitchReadingStale() async throws {
        let wire = Wire(), printer = ScriptedG80()
        let app = await g80Home(wire, printer: printer)
        app.g80.form.indices[.dip] = 0
        var dip = DIP(189)
        dip.baud = 2
        app.g80.form.dip = dip
        let write = try XCTUnwrap(app.g80.prepareWrite(.bits))
        let failure = await app.g80.outcome(of: write)
        XCTAssertNil(failure)
        XCTAssertEqual(printer[.bits], [64 | (189 & 63)], "the printer now runs at 115200")

        let before = sent(wire).count
        XCTAssertNil(app.home.prepare(.beeper(false)), "the reading still says 9600")
        XCTAssertEqual(app.home.messages[.beep]?.text, stale)
        XCTAssertNil(app.home.prepare(.autoCut(false)))
        XCTAssertEqual(sent(wire).count, before, "nothing was written")
        XCTAssertNotNil(app.home.prepare(.cutBeep(false)), "a DIP packet cannot change the cut beep")

        await app.home.readSettings()
        var expected = DIP(printer[.bits][0])
        expected.checked &= ~UInt8(2)
        XCTAssertEqual(try packets(app.home.prepare(.beeper(false))), [try expected.packet()],
                       "written with the baud read again")
    }

    /// Bytes the app cannot classify (a POS send to the same printer) may change anything.
    func testAnUnknownWriteMakesTheReadingStale() async throws {
        let app = await g80Home(Wire())
        _ = await app.pos.send(Data([0x1F, 0x1B, 0x1F, 0xA1, 0x10]))
        XCTAssertNil(app.home.prepare(.beeper(false)))
        XCTAssertEqual(app.home.messages[.beep]?.text, stale)
    }

    /// Home's own paper width packet cannot change the switches: no new read is needed.
    func testAPacketForAnotherSettingKeepsTheReading() async throws {
        let app = await g80Home(Wire())
        await app.home.run(try XCTUnwrap(app.home.prepare(.paperWidth(1))))
        XCTAssertNotNil(app.home.prepare(.beeper(false)))
        await app.home.run(try XCTUnwrap(app.home.prepare(.beeper(false))))
        XCTAssertEqual(app.home.messages[.beep], .success("Saved. The printer reports Off."))
        XCTAssertNotNil(app.home.prepare(.chineseMode(false)), "the read-back is a fresh reading")
    }

    /// A write that lands while the confirmation is open refuses the accepted bytes.
    func testAWriteWhileTheConfirmationIsOpenRefusesIt() async throws {
        let wire = Wire()
        let app = await g80Home(wire)
        let operation = try XCTUnwrap(app.home.prepare(.beeper(false)))
        _ = await app.pos.send(Data([0x0A]))
        let before = sent(wire).count
        await app.home.run(operation)
        XCTAssertEqual(sent(wire).count, before, "nothing was written")
        XCTAssertEqual(app.home.messages[.beep]?.text, stale)
    }

    /// The confirmation shows every value the packet carries, with the change marked.
    func testTheConfirmationShowsTheWholePacket() async throws {
        let app = await g80Home(Wire())
        XCTAssertEqual(app.home.prepare(.beeper(false))?.confirmationDetail, """
            Beeper: Off
            Baud: 9600
            Cutter: Enabled
            Beeper: Enabled → Disabled
            Density: Normal
            Prohibit Chinese: No
            Characters: 48
            Drawer: Open only
            """)
        XCTAssertEqual(app.home.prepare(.cutBeep(false))?.confirmationDetail,
                       "Beep on cut: On → Off\nDuration: 2 · Beep count: 3")
    }

    // MARK: A new address

    /// The G80 acknowledged the address but still reports the old one: the bar stays.
    func testAG80IsFollowedOnlyWhenItReportsTheNewAddress() async throws {
        let wire = Wire(), printer = ScriptedG80()
        printer.ignoresWrites = true
        let app = makeApp(wire, tool: nil)
        wire.respond = { printer.respond($0) }
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.home.setFamily(.g80)
        await app.home.run(try XCTUnwrap(app.home.prepare(.address(ip: "127.0.0.3", mask: "", gateway: "127.0.0.1"))))
        XCTAssertTrue(wire.events.contains { $0.hasPrefix("net 127.0.0.3:9100") }, "asked at the new address")
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.1", "not followed")
        XCTAssertEqual(app.home.messages[.network], .failure(
            "Sent, but the printer did not answer at 127.0.0.3. Still using 127.0.0.1. Turn it off and on, then use Find."))
    }

    /// Nothing answers at the POS printer's new address: the bar stays.
    func testAPOSPrinterIsFollowedOnlyWhenItAnswersThere() async throws {
        let wire = Wire()
        wire.openHook = { label in
            if label.hasPrefix("net 127.0.0.2") { throw TransportError.deviceNotFound(label) }
        }
        let app = makeApp(wire, tool: nil)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.home.setFamily(.pos)
        await app.home.run(try XCTUnwrap(app.home.prepare(.address(ip: "127.0.0.2", mask: "255.0.0.0",
                                                                    gateway: "127.0.0.1"))))
        XCTAssertTrue(wire.events.contains { $0.hasPrefix("net 127.0.0.1:9100 1F 1B 1F B2") }, "\(wire.events)")
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.1", "not followed")
        XCTAssertEqual(app.home.messages[.network], .failure(
            "Sent, but the printer did not answer at 127.0.0.2. Still using 127.0.0.1. Turn it off and on, then use Find."))
    }

    /// Another printer was remembered at the new address: that choice is kept, and Home asks.
    func testFollowingNeverReplacesAnotherChoiceAtTheNewAddress() async throws {
        let defaults = temporaryDefaults()
        let app = makeApp(Wire(), tool: nil, defaults: defaults)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.2" }
        app.home.setFamily(.g80)
        app.updateSettings { $0.printerIP = "127.0.0.1" }
        app.home.setFamily(.pos)
        await app.home.run(try XCTUnwrap(app.home.prepare(.address(ip: "127.0.0.2", mask: "255.0.0.0",
                                                                    gateway: "127.0.0.1"))))
        XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.2")
        XCTAssertNil(app.home.family, "the two choices disagree: Home asks")
        XCTAssertEqual((defaults.dictionary(forKey: HomeModel.familiesKey) as? [String: String])?["tcp:127.0.0.2"], "g80")
    }

    // MARK: Which printer it is

    /// An address can be reused by another printer: a remembered family is used for the
    /// address the app was left on, and after that only once the user confirms it.
    func testARememberedNetworkChoiceIsUsedOnlyWhereTheAppWasLeft() throws {
        let defaults = temporaryDefaults()
        let first = makeApp(Wire(), tool: nil, defaults: defaults)
        first.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        first.home.setFamily(.g80)

        let url = temporarySettingsURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try iniData(port: .net, ip: "127.0.0.1").write(to: url)
        let relaunched = makeApp(Wire(), tool: nil, defaults: defaults, settingsURL: url)
        XCTAssertEqual(relaunched.home.family, .g80, "the printer the app was left on")

        let elsewhere = makeApp(Wire(), tool: nil, defaults: defaults)
        elsewhere.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        XCTAssertNil(elsewhere.home.family, "the address may belong to another printer now")
        elsewhere.home.setFamily(.g80)
        XCTAssertEqual(elsewhere.home.family, .g80)
        elsewhere.updateSettings { $0.printerIP = "127.0.0.9" }
        elsewhere.updateSettings { $0.printerIP = "127.0.0.1" }
        XCTAssertNil(elsewhere.home.family, "asked again once the address changed")
    }

    /// Without a serial number, a printer plugged in again may be another one of the same model.
    func testAUSBPrinterWithoutSerialNumberIsAskedAgainWhenPluggedInAgain() {
        let app = makeApp(Wire(), tool: nil)
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        XCTAssertEqual(app.home.family, .pos, "the descriptors suggest")
        app.home.setFamily(.g80)
        XCTAssertEqual(app.home.family, .g80)
        let again = USBPrinter(vendorID: printerA.vendorID, productID: printerA.productID, product: printerA.product,
                               locationID: printerA.locationID, interfaceNumber: 0, sessionID: 31)
        app.detect.apply([again])
        XCTAssertEqual(app.home.printer?.key.address, .usb(again))
        XCTAssertNil(app.home.family, "the app cannot tell it is the same printer")
        app.home.setFamily(.g80)
        XCTAssertEqual(app.home.family, .g80)

        // A serial number tells printers apart: its choice is kept across attaches.
        let strong = makeApp(Wire(), tool: nil)
        strong.detect.apply([g80USB])
        strong.selectUSB(g80USB.id)
        strong.home.setFamily(.pos)
        let replugged = USBPrinter(vendorID: 0x0471, productID: 0x0055, serialNumber: "G80-001", product: "GP-G80",
                                   locationID: 0x0150_0000, interfaceNumber: 0, sessionID: 41)
        strong.detect.apply([replugged])
        strong.selectUSB(replugged.id)
        XCTAssertEqual(strong.home.family, .pos)
    }

    // MARK: The form

    /// What was typed or chosen belongs to one printer and family.
    func testTheFormStartsOverForAnotherPrinterOrFamily() async {
        let app = await g80Home(Wire())
        app.home.form.ip = "192.0.2.99"
        app.home.form.switches[.beeper] = false
        app.home.form.density = 9
        app.selectUSB(printerA.id)
        XCTAssertEqual(app.home.form, HomeForm())
        app.home.form.density = 3
        app.home.form.gateway = "192.0.2.1"
        app.home.setFamily(.g80)
        XCTAssertEqual(app.home.form, HomeForm())
    }
}

// MARK: - Review of 4d31e6e

extension HomeSafetyTests {
    /// N3: a cut-beep packet followed by a DIP packet in one editor transfer may change both
    /// groups: Home's switches ask for a new read instead of writing the old baud back.
    func testACombinedEditorPayloadMakesBothReadingsStale() async throws {
        let w = Wire(), a = await g80Home(w)
        let beep = try CutBeep(enabled: 1, count: 3, duration: 2).packet()
        let dip = try DIP(125).packet()
        a.g80.hex = true
        a.g80.editor = hex(beep + dip)
        let op = try XCTUnwrap(a.g80.prepareTransfer())
        let failure = await a.g80.outcome(of: op)
        XCTAssertNil(failure)
        XCTAssertEqual(sent(w).last, hex(beep + dip))
        XCTAssertNil(a.home.prepare(.beeper(false)), "the DIP reading is stale")
        XCTAssertEqual(a.home.messages[.beep]?.text, stale)
    }

    /// N3: only exactly one complete cut-beep packet counts as a cut-beep write.
    func testOnlyOneWholeCutBeepPacketIsClassified() throws {
        let beep = try CutBeep(enabled: 1, count: 3, duration: 2).packet()
        XCTAssertEqual(PrinterDispatch.groups(changedBy: beep), [.cutBeep])
        XCTAssertEqual(PrinterDispatch.groups(changedBy: try CutBeep(enabled: -1, count: 3, duration: 2).packet()), [.cutBeep])
        XCTAssertEqual(PrinterDispatch.groups(changedBy: beep + Data([0x0A])), Set(SettingsGroup.allCases))
        XCTAssertEqual(PrinterDispatch.groups(changedBy: beep + beep), Set(SettingsGroup.allCases))
    }
}
