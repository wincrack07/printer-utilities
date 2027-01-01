import XCTest
import PrinterKit
@testable import POSTestCore

/// Printer.ini model, print content, AutoSend scheduler and send flows against MockTransport.
final class SettingsAndFlowTests: XCTestCase {
    // MARK: Printer.ini (§4)

    func originalINI() throws -> Data { try Data(contentsOf: try fixture("Printer", "ini")) }

    func testLoadOriginalPrinterINI() throws {
        let settings = POSSettings(data: try originalINI())
        XCTAssertEqual(settings.printerIP, "192.0.2.10")
        XCTAssertEqual(settings.port, .usb)
        XCTAssertEqual(settings.model, .pos58)
        XCTAssertEqual(settings.baudRate, 19200)
        XCTAssertEqual(settings.codePage, 1252)
        XCTAssertEqual(settings.qrECCLevel, "15%")
        XCTAssertEqual(settings.qrScale, "5")
        XCTAssertEqual(settings.qrTest.eccIndex, 1)
        XCTAssertEqual(settings.qrTest.scale, 5)
        XCTAssertEqual(settings.net.ip, "192.0.2.20")
        XCTAssertEqual(settings.net.mask, "255.255.255.0")
        XCTAssertEqual(settings.net.gateway, "192.0.2.1")
        XCTAssertEqual(settings.net.ssid, "example-wifi")
        XCTAssertEqual(settings.net.key, "example-key")
        XCTAssertEqual(settings.net.keyType, 3)
        XCTAssertEqual(settings.bluetoothName, "ExamplePrinter")
        XCTAssertEqual(settings.bluetoothPin, "000000")
        XCTAssertEqual(settings.p80Switch, 0xC0)
        XCTAssertEqual(settings.blackMark.printStart, 30)
        XCTAssertEqual(settings.blackMark.cutOffset, 25)
        XCTAssertEqual(settings.blackMark.maxWidth, 12)
        XCTAssertEqual(settings.blackMark.maxLength, 250)
    }

    /// Row 75 and every Printer.ini number: out-of-range values from an imported file keep the
    /// defaults, and the P76 cut offset rejects an absurd BLMMAX instead of trapping.
    func testHostilePrinterINIKeepsDefaults() throws {
        let text = """
        [Printer Set]\r\nPort Select=9\r\nPrinter Select=-3\r\nBaudRate Select=123456789012\r\n\
        [CodePage Select]\r\nCodePage=-1\r\n[NET]\r\nKEYT=99\r\n\
        [SET]\r\nBLMMAX=99999999999999\r\nBLMLCUT=-5\r\nBLMPRTCUT=1000000\r\nBLMWITCH=0x7FFFFFFF\r\nP80SW=99999\r\n\
        [Mac]\r\nCopies=99999999\r\nCycle=0\r\nConnectTimeout=1000\r\nDataBits=99\r\nFlowControl=7\r\n
        """
        let settings = POSSettings(data: Data(text.utf8))
        let defaults = POSSettings()
        XCTAssertEqual(settings.port, defaults.port)
        XCTAssertEqual(settings.model, defaults.model)
        XCTAssertEqual(settings.baudRate, 9600)
        XCTAssertEqual(settings.codePage, 936)
        XCTAssertEqual(settings.net.keyType, defaults.net.keyType)
        XCTAssertEqual(settings.blackMark, BlackMark())
        XCTAssertEqual(settings.p80Switch, 0xFF)
        XCTAssertEqual(settings.copies, 1)
        XCTAssertEqual(settings.cycle, AutoSend.defaultCycle)
        XCTAssertEqual(settings.connectTimeout, 1)
        XCTAssertEqual(settings.dataBits, 8)
        XCTAssertEqual(settings.flowControl, defaults.flowControl)

        var edge = POSSettings(data: Data("[SET]\r\nBLMMAX=500\r\nBLMLCUT=1000\r\nBLMPRTCUT=0\r\nBLMWITCH=3\r\n".utf8)).blackMark
        XCTAssertEqual([edge.maxLength, edge.cutOffset, edge.printStart, edge.maxWidth], [500, 1000, 0, 3])

        edge.units = .p76
        edge.cutOffset = 60
        edge.maxLength = .max
        XCTAssertThrowsError(try edge.cutOffsetCommand()) {
            XCTAssertEqual($0 as? POSError, .outOfRange(field: "BLMMAX", value: .max, range: 50...500))
        }
        edge.maxLength = 49
        XCTAssertThrowsError(try edge.cutOffsetUnits())
        edge.maxLength = 50
        edge.cutOffset = 1000
        XCTAssertThrowsError(try edge.cutOffsetUnits(), "cut offset beyond the mark-to-mark length")
    }

    /// Row 124: the QR sheet opens at 7% / 7 by default, and with the values stored in Printer.ini.
    func testQRDefaultsAndStoredValues() throws {
        var settings = POSSettings()
        XCTAssertEqual([settings.qrECCLevel, settings.qrScale], ["7%", "7"])
        XCTAssertEqual(settings.qrTest, QRTest())
        var qr = QRTest()
        qr.eccIndex = 2
        qr.scale = 12
        settings.storeQR(qr)
        let reloaded = POSSettings(data: try settings.fileData())
        XCTAssertEqual([reloaded.qrECCLevel, reloaded.qrScale], ["25%", "12"])
        XCTAssertEqual(reloaded.qrTest.eccIndex, 2)
        XCTAssertEqual(reloaded.qrTest.scale, 12)
        let hostile = POSSettings(data: Data("[QR]\r\nECCLevel=99%\r\nScale=40\r\n".utf8))
        XCTAssertEqual(hostile.qrTest, QRTest())
    }

    func testRoundTripPreservesOriginalLines() throws {
        let original = try originalINI()
        let settings = POSSettings(data: original)
        let written = try settings.fileData()
        let originalText = String(decoding: original, as: UTF8.self)
        let writtenText = String(decoding: written, as: UTF8.self)
        // Every original line is kept verbatim and in order; only the new [SET] keys and [Mac] section are added.
        let originalLines = originalText.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        let writtenLines = writtenText.components(separatedBy: "\r\n")
        var cursor = writtenLines.startIndex
        for line in originalLines {
            guard let found = writtenLines[cursor...].firstIndex(of: line) else { return XCTFail("missing \(line)") }
            cursor = found + 1
        }
        XCTAssertTrue(writtenText.contains("[Mac]\r\n"))
        XCTAssertTrue(writtenText.contains("P58SW=0\r\n"))
        XCTAssertEqual(POSSettings(data: written), POSSettings(ini: IniFile(data: written, fallback: .gbk)))
        var reloaded = POSSettings(data: written)
        XCTAssertEqual(reloaded.printerIP, settings.printerIP)
        XCTAssertEqual(reloaded.p80Switch, settings.p80Switch)
        reloaded.p80Switch = 0xC0
        reloaded.serialPath = "/dev/cu.test"
        reloaded.net.ssid = "咖啡店"
        reloaded.gs8LStandardLength = true
        let again = POSSettings(data: try reloaded.fileData())
        XCTAssertEqual(again.p80Switch, 0xC0)
        XCTAssertEqual(again.ini["SET", "P80SW"], "-64")
        XCTAssertEqual(again.serialPath, "/dev/cu.test")
        XCTAssertEqual(again.net.ssid, "咖啡店")
        XCTAssertTrue(again.gs8LStandardLength)
        // GBK on disk, as the Windows tool expects.
        XCTAssertTrue(try reloaded.fileData().contains(try PrinterTextEncoding.gbk.encode("咖啡店")))
    }

    func testDefaultsAndFiles() throws {
        let defaults = POSSettings()
        XCTAssertEqual(defaults.printerIP, "192.168.123.100")
        XCTAssertEqual(defaults.port, .net)
        XCTAssertEqual(defaults.model, .pos80)
        XCTAssertEqual(defaults.ini["Port Name", "Com Name"], "COM1")
        XCTAssertEqual(defaults.ini["Port Name", "Lpt Name"], "LPT1")
        XCTAssertEqual(defaults.target, .net(host: "192.168.123.100", port: 9100, connectTimeout: .seconds(1)))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pos-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Printer.ini")
        XCTAssertEqual(POSSettings.load(from: url), POSSettings())
        var s = POSSettings()
        s.model = .pos58
        s.usbLocation = "01100000/0"
        s.port = .usb
        try s.save(to: url)
        let loaded = POSSettings.load(from: url)
        XCTAssertEqual(loaded.model, .pos58)
        XCTAssertEqual(loaded.target, .usb(locationID: 0x0110_0000, interfaceNumber: 0))
        XCTAssertTrue(POSSettings.defaultURL.path.hasSuffix("Application Support/POS Printer Test/Printer.ini"))
    }

    func testSerialConfiguration() {
        var s = POSSettings()
        s.port = .com
        XCTAssertNil(s.target)
        s.serialPath = "/dev/cu.usbserial-test"
        s.baudRate = 19200
        s.flowControl = .xonXoff
        s.parity = .even
        s.stopBits = .two
        s.dataBits = 7
        XCTAssertEqual(s.serialConfiguration, SerialConfiguration(baud: 19200, dataBits: 7, parity: .even, stopBits: 2,
                                                                  flow: .xonXoff, dtr: true))
        s.parity = .mark
        s.stopBits = .onePointFive
        s.dataBits = 4
        XCTAssertEqual(s.serialConfiguration.parity, .none)
        XCTAssertEqual(s.serialConfiguration.stopBits, 1)
        XCTAssertEqual(s.serialConfiguration.dataBits, 5)
        XCTAssertEqual(POSFlowControl.rtsXonXoff.serialFlow, .rtsCTSAndXonXoff)
        XCTAssertEqual(s.effectiveMonitorIP, s.printerIP)
        s.monitorUsesPrinterIP = false
        s.monitorIP = "10.0.0.1"
        XCTAssertEqual(s.effectiveMonitorIP, "10.0.0.1")
    }

    // MARK: Print content (§2.4)

    func testHexParser() throws {
        XCTAssertEqual(try POSHex.parse("1B 40\r\n0a  A\n1d5601"), Data([0x1B, 0x40, 0x0A, 0x0A, 0x1D, 0x56, 0x01]))
        XCTAssertThrowsError(try POSHex.parse("1G")) { XCTAssertEqual($0 as? POSError, .invalidHex) }
        // Odd-length tokens follow the original's pair scan (@41d690).
        XCTAssertEqual(try POSHex.parse("123"), Data([0x12, 0x03]))
        XCTAssertEqual(try POSHex.parse("12345 6"), Data([0x12, 0x34, 0x05, 0x06]))
        XCTAssertEqual(try POSHex.parse("a\r\nbC"), Data([0x0A, 0xBC]))
        XCTAssertEqual(try POSHex.parse("  \n"), Data())
        XCTAssertThrowsError(try POSHex.parse("12G")) { XCTAssertEqual($0 as? POSError, .invalidHex) }
        XCTAssertThrowsError(try POSHex.parse("0x1B")) { XCTAssertEqual($0 as? POSError, .invalidHex) }
        XCTAssertThrowsError(try POSHex.parse("1B,40")) { XCTAssertEqual($0 as? POSError, .invalidHex) }
        XCTAssertThrowsError(try POSHex.parse("１B")) { XCTAssertEqual($0 as? POSError, .invalidHex) }
        // Leniency beyond the original: tab separates tokens.
        XCTAssertEqual(try POSHex.parse("1B\t40\t5"), Data([0x1B, 0x40, 0x05]))
        XCTAssertEqual(POSHex.format(Data([0x41, 0x0D, 0x0A, 0x42])), " 41 0D 0A\n 42")
    }

    func testContentPayloadAndToggle() throws {
        let tab = ContentBuffer(text: "Hi\n中")
        XCTAssertEqual(try tab.payload(encoding: .gbk), Data([0x48, 0x69, 0x0D, 0x0A, 0xD6, 0xD0]))
        let hex = try tab.toggledHex(encoding: .gbk)
        XCTAssertTrue(hex.hexMode)
        XCTAssertEqual(hex.text, " 48 69 0D 0A\n D6 D0")
        XCTAssertEqual(try hex.payload(encoding: .gbk), try tab.payload(encoding: .gbk))
        XCTAssertEqual(try hex.toggledHex(encoding: .gbk), tab)
        XCTAssertThrowsError(try ContentBuffer().payload(encoding: .gbk)) { XCTAssertEqual($0 as? POSError, .emptyInput) }
        XCTAssertThrowsError(try ContentBuffer(text: "zz", hexMode: true).payload(encoding: .gbk))
    }

    func testPrintJobCopiesNumberingAndTimestamp() throws {
        let sends = try PrintJobBuilder.job(payload: Data("AB".utf8), copies: 2, numbered: true,
                                            timestamp: "2026-12-31 10:00:00", encoding: .gbk)
        XCTAssertEqual(sends, [Data("No.1\r\n".utf8), Data("AB".utf8), Data("\r\n2026-12-31 10:00:00\r\n".utf8),
                               Data("No.2\r\n".utf8), Data("AB".utf8), Data("\r\n2026-12-31 10:00:00\r\n".utf8)])
        XCTAssertEqual(try PrintJobBuilder.job(payload: Data([1]), copies: 1, numbered: false, timestamp: nil, encoding: .gbk),
                       [Data([1])])
        XCTAssertThrowsError(try PrintJobBuilder.job(payload: Data([1]), copies: 0, numbered: false, timestamp: nil, encoding: .gbk))
        XCTAssertEqual(PrintJobBuilder.clockText(Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!),
                       "1970-01-01 00:00:00")
        XCTAssertEqual(try PrintJobBuilder.autoSendPayload(ContentBuffer(text: "x"), cutPaper: true, encoding: .gbk),
                       POSCommand.autoSendCut)
        XCTAssertEqual(try PrintJobBuilder.autoSendPayload(ContentBuffer(text: "x"), cutPaper: false, encoding: .gbk), Data("x".utf8))
    }

    // MARK: AutoSend (rows 22–24)

    func testAutoSendWithFakeClock() async {
        let sleeper = FakeSleeper(budget: 3)
        let sent = Collector<Data>()
        let progress = Collector<AutoSend.Progress>()
        let (totals, error) = await AutoSend.run(cycleMilliseconds: 250, payload: Data([1, 2]), sleeper: sleeper,
                                                 send: { sent.append($0) }, progress: { progress.append($0) })
        XCTAssertNil(error)
        XCTAssertEqual(totals, AutoSend.Progress(count: 4, bytes: 8))
        XCTAssertEqual(sent.items.count, 4)
        XCTAssertEqual(sleeper.sleeps, [.milliseconds(250), .milliseconds(250), .milliseconds(250), .milliseconds(250)])
        XCTAssertEqual(progress.items.map(\.count), [1, 2, 3, 4])
    }

    func testAutoSendClampsCycleAndStopsOnError() async {
        let sleeper = FakeSleeper()
        let (totals, error) = await AutoSend.run(cycleMilliseconds: 0, payload: Data([1]), limit: 2, sleeper: sleeper, send: { _ in })
        XCTAssertNil(error)
        XCTAssertEqual(totals.count, 2)
        XCTAssertEqual(sleeper.sleeps, [.milliseconds(1)])
        let high = FakeSleeper(budget: 0)
        _ = await AutoSend.run(cycleMilliseconds: 99999, payload: Data([1]), sleeper: high, send: { _ in })
        XCTAssertEqual(high.sleeps, [.milliseconds(65535)])
        let failing = await AutoSend.run(cycleMilliseconds: 10, payload: Data([1]), sleeper: FakeSleeper(),
                                         send: { _ in throw TransportError.disconnected })
        XCTAssertEqual(failing.0.count, 0)
        XCTAssertEqual(failing.1 as? TransportError, .disconnected)
    }

    /// A send that fails after Stop still reports its error; only the stop itself does not.
    func testAutoSendReportsAFailureThatEndsAfterStop() async {
        let failed = Task {
            await AutoSend.run(cycleMilliseconds: 10, payload: Data([1]), sleeper: FakeSleeper(), send: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw FrameInterrupted(unknownOf: 1, reason: TransportError.disconnected)
            })
        }
        let (_, error) = await failed.value
        XCTAssertTrue(error is FrameInterrupted)
        let stopped = Task {
            await AutoSend.run(cycleMilliseconds: 10, payload: Data([1]), sleeper: FakeSleeper(), send: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw TransportError.cancelled
            })
        }
        let (_, none) = await stopped.value
        XCTAssertNil(none)
    }

    // MARK: Link flows against MockTransport

    func testNETOpensOneConnectionPerWrite() async throws {
        let mock = MockTransport()
        let factory = RecordingFactory(mock: mock)
        let link = POSLink(factory: factory.factory)
        let bytes = try await link.send(try PrintJobBuilder.job(payload: Data("AB".utf8), copies: 2, numbered: true,
                                                               timestamp: nil, encoding: .gbk),
                                        to: .net(host: "10.0.0.5", port: 9100, connectTimeout: .seconds(1)))
        XCTAssertEqual(bytes, 2 * (6 + 2))
        XCTAssertEqual(factory.targets.count, 4)
        let open = await mock.isOpen
        XCTAssertFalse(open)
        let writes = await mock.writes
        XCTAssertEqual(writes, [Data("No.1\r\n".utf8), Data("AB".utf8), Data("No.2\r\n".utf8), Data("AB".utf8)])
    }

    func testUSBKeepsPortOpenThenClosesWhenIdle() async throws {
        let mock = MockTransport()
        let factory = RecordingFactory(mock: mock)
        let link = POSLink(factory: factory.factory, idleClose: .milliseconds(50))
        let usb = POSTarget.usb(locationID: nil, interfaceNumber: nil)
        try await link.send(POSCommand.cutPaper, to: usb)
        try await link.send(POSLogo.fspPrint(scale: .normal, cut: true), to: usb)
        XCTAssertEqual(factory.targets.count, 1)
        var open = await mock.isOpen
        XCTAssertTrue(open)
        try await Task.sleep(for: .milliseconds(300))
        open = await mock.isOpen
        XCTAssertFalse(open)
        let writes = await mock.writes
        XCTAssertEqual(writes, [POSCommand.cutPaper] + POSLogo.fspPrint(scale: .normal, cut: true))
    }

    func testStepsHonourPauses() async throws {
        let mock = MockTransport()
        let link = POSLink(factory: RecordingFactory(mock: mock).factory)
        let start = ContinuousClock.now
        try await link.send([POSStep(Data([1]), pause: .milliseconds(120)), POSStep(Data([2]))],
                            to: .serial(path: "/dev/null-test", configuration: SerialConfiguration()))
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .milliseconds(110))
        await link.close()
    }

    func testRefusedRequestOpensNothing() async {
        let factory = RecordingFactory(mock: MockTransport())
        let link = POSLink(factory: factory.factory)
        let refused = POSRequest(target: .usb(locationID: nil, interfaceNumber: nil)) { throw POSLinkError.staleTarget }
        do {
            try await link.send([POSStep(Data([1]))], to: refused)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? POSLinkError, .staleTarget)
        }
        XCTAssertTrue(factory.targets.isEmpty)
    }

    func testDriverTestText() {
        XCTAssertEqual(DriverTest.lines.count, 7)
        XCTAssertEqual(DriverTest.lines[0], "恭喜！")
        XCTAssertEqual(DriverTest.parseDefaultDestination("system default destination: Receipt_80\n"), "Receipt_80")
        XCTAssertNil(DriverTest.parseDefaultDestination("no system default destination\n"))
    }
}
