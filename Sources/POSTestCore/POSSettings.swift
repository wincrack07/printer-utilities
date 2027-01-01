import Foundation
import PrinterKit

/// Persistent settings, stored in a Printer.ini-compatible file (§4).
///
/// Keys of the original keep their sections and names. macOS-only values live in a
/// `[Mac]` section, which the Windows tool ignores. Unknown keys and comments survive
/// load and save because the underlying ``IniFile`` keeps them.
public struct POSSettings: Equatable, Sendable {
    // [Printer Address]
    /// `IP`: Printer IP of the main window.
    public var printerIP = "192.168.123.100"
    // [Printer Set]
    /// `Port Select`.
    public var port: POSPort = .net
    /// `Printer Select`.
    public var model: PrinterModel = .pos80
    /// `BaudRate Select`.
    public var baudRate = 9600
    // [CodePage Select]
    /// `CodePage`: InputBox Windows code page.
    public var codePage = 936
    // [QR]
    /// `ECCLevel`, combo text such as "25%". Default: the dialog's first item.
    public var qrECCLevel = "7%"
    /// `Scale`, combo text. Default: the dialog's "7".
    public var qrScale = "7"
    // [NET]
    /// Net Settings dialog values (`IPADDR`, `MASK`, `GATE`, `SSID`, `KEY`, `KEYT`).
    public var net = NetSettings()
    // [SET]
    /// `BtName`.
    public var bluetoothName = "Printer001"
    /// `BtPinKey`.
    public var bluetoothPin = "123456"
    /// `P80SW`.
    public var p80Switch: UInt8 = 0
    /// `P58SW`.
    public var p58Switch: UInt8 = 0
    /// `P76ESW`.
    public var p76eSwitch: UInt8 = 0
    /// `BLMLCUT`, `BLMPRTCUT`, `BLMMAX`, `BLMWITCH`.
    public var blackMark = BlackMark()

    // [Mac]
    /// Serial callout path (the Windows `Com Name` is kept unchanged).
    public var serialPath = ""
    /// Main window flow control.
    public var flowControl: POSFlowControl = .rts
    /// Port Settings data bits.
    public var dataBits = 8
    /// Port Settings parity.
    public var parity: POSParity = .none
    /// Port Settings stop bits.
    public var stopBits: POSStopBits = .one
    /// Port Settings lock of the serial fields.
    public var lockSerial = false
    /// Port Settings connect timeout, 1…30 s.
    public var connectTimeout = 1
    /// Port Settings monitor IP.
    public var monitorIP = "192.168.123.100"
    /// Port Settings "Default": monitor the Printer IP.
    public var monitorUsesPrinterIP = true
    /// Fixed USB location (hex). Empty selects the first available printer.
    public var usbLocation = ""
    /// CUPS destination for Driver Print. Empty uses the system default.
    public var driverQueue = ""
    /// Repeat count.
    public var copies = 1
    /// AutoSend cycle in ms.
    public var cycle = AutoSend.defaultCycle
    /// GS 8 L "standard length" toggle (k + 11 instead of the original k + 9).
    public var gs8LStandardLength = false

    /// The document the values were read from; unknown keys are preserved on save.
    public private(set) var document = IniFile()

    /// Defaults of the original.
    public init() {}

    /// Read values from a Printer.ini document. Missing keys, and numbers outside the range
    /// the original's controls allow, keep their defaults, so an imported file cannot make a
    /// later command trap or build an absurd job.
    public init(ini: IniFile) {
        document = ini
        func str(_ s: String, _ k: String) -> String? { ini.value(k, in: s).map(IniFile.unquoted) }
        func int(_ s: String, _ k: String) -> Int? { ini.int(k, in: s) }
        if let v = str("Printer Address", "IP") { printerIP = v }
        if let v = int("Printer Set", "Port Select"), let p = POSPort(rawValue: v) { port = p }
        if let v = int("Printer Set", "Printer Select"), let m = PrinterModel(rawValue: v) { model = m }
        if let v = int("Printer Set", "BaudRate Select"), POSOptions.baudRates.contains(v) { baudRate = v }
        if let v = int("CodePage Select", "CodePage"), (1...65535).contains(v) { codePage = v }
        if let v = str("QR", "ECCLevel"), POSOptions.qrErrorCorrection.contains(v) { qrECCLevel = v }
        if let v = str("QR", "Scale"), let n = Int(v), POSOptions.qrScales.contains(n) { qrScale = String(n) }
        if let v = str("NET", "IPADDR") { net.ip = v }
        if let v = str("NET", "MASK") { net.mask = v }
        if let v = str("NET", "GATE") { net.gateway = v }
        if let v = str("NET", "SSID") { net.ssid = v }
        if let v = str("NET", "KEY") { net.key = v }
        if let v = int("NET", "KEYT"), (0..<POSOptions.wifiKeyTypes.count).contains(v) { net.keyType = v }
        if let v = str("SET", "BtName") { bluetoothName = v }
        if let v = str("SET", "BtPinKey") { bluetoothPin = v }
        p80Switch = DIPModel.byte(fromINI: str("SET", "P80SW"))
        p58Switch = DIPModel.byte(fromINI: str("SET", "P58SW"))
        p76eSwitch = DIPModel.byte(fromINI: str("SET", "P76ESW"))
        if let v = int("SET", "BLMLCUT"), BlackMark.offsetRange.contains(v) { blackMark.cutOffset = v }
        if let v = int("SET", "BLMPRTCUT"), BlackMark.offsetRange.contains(v) { blackMark.printStart = v }
        if let v = int("SET", "BLMMAX"), BlackMark.maxLengthRange.contains(v) { blackMark.maxLength = v }
        if let v = int("SET", "BLMWITCH"), BlackMark.maxWidthRange.contains(v) { blackMark.maxWidth = v }

        if let v = str("Mac", "SerialPath") { serialPath = v }
        if let v = int("Mac", "FlowControl"), let f = POSFlowControl(rawValue: v) { flowControl = f }
        if let v = int("Mac", "DataBits"), POSOptions.dataBits.contains(v) { dataBits = v }
        if let v = int("Mac", "Parity"), let p = POSParity(rawValue: v) { parity = p }
        if let v = int("Mac", "StopBits"), let s = POSStopBits(rawValue: v) { stopBits = s }
        if let v = ini.bool("LockSerial", in: "Mac") { lockSerial = v }
        if let v = int("Mac", "ConnectTimeout"), POSOptions.connectTimeouts.contains(v) { connectTimeout = v }
        if let v = str("Mac", "MonitorIP") { monitorIP = v }
        if let v = ini.bool("MonitorUsesPrinterIP", in: "Mac") { monitorUsesPrinterIP = v }
        if let v = str("Mac", "USBLocation") { usbLocation = v }
        if let v = str("Mac", "DriverQueue") { driverQueue = v }
        if let v = int("Mac", "Copies"), PrintJobBuilder.copiesRange.contains(v) { copies = v }
        if let v = int("Mac", "Cycle"), AutoSend.cycleRange.contains(v) { cycle = v }
        if let v = ini.bool("GS8LStandardLength", in: "Mac") { gs8LStandardLength = v }
    }

    /// Parse Printer.ini bytes (UTF-8, UTF-16 with BOM, or GBK as written by the Windows tool).
    public init(data: Data) { self.init(ini: IniFile(data: data, fallback: .gbk)) }

    /// The document with every value written back, preserving unknown keys and order.
    public var ini: IniFile {
        var ini = document
        ini["Printer Address", "IP"] = printerIP
        ini.setInt(port.rawValue, for: "Port Select", in: "Printer Set")
        ini.setInt(model.rawValue, for: "Printer Select", in: "Printer Set")
        ini.setInt(baudRate, for: "BaudRate Select", in: "Printer Set")
        ini.setInt(codePage, for: "CodePage", in: "CodePage Select")
        ini["QR", "ECCLevel"] = qrECCLevel
        ini["QR", "Scale"] = qrScale
        ini["NET", "IPADDR"] = net.ip
        ini["NET", "MASK"] = net.mask
        ini["NET", "GATE"] = net.gateway
        ini["NET", "SSID"] = net.ssid
        ini["NET", "KEY"] = net.key
        ini.setInt(net.keyType, for: "KEYT", in: "NET")
        ini["SET", "BtName"] = bluetoothName
        ini["SET", "BtPinKey"] = bluetoothPin
        ini["SET", "P80SW"] = DIPModel.iniValue(p80Switch)
        ini["SET", "P58SW"] = DIPModel.iniValue(p58Switch)
        ini["SET", "P76ESW"] = DIPModel.iniValue(p76eSwitch)
        ini.setInt(blackMark.printStart, for: "BLMPRTCUT", in: "SET")
        ini.setInt(blackMark.cutOffset, for: "BLMLCUT", in: "SET")
        ini.setInt(blackMark.maxWidth, for: "BLMWITCH", in: "SET")
        ini.setInt(blackMark.maxLength, for: "BLMMAX", in: "SET")
        if ini["Port Name", "Com Name"] == nil { ini["Port Name", "Com Name"] = "COM1" }
        if ini["Port Name", "Lpt Name"] == nil { ini["Port Name", "Lpt Name"] = "LPT1" }
        if ini["Language Select", "Language"] == nil { ini.setInt(0, for: "Language", in: "Language Select") }

        ini["Mac", "SerialPath"] = serialPath
        ini.setInt(flowControl.rawValue, for: "FlowControl", in: "Mac")
        ini.setInt(dataBits, for: "DataBits", in: "Mac")
        ini.setInt(parity.rawValue, for: "Parity", in: "Mac")
        ini.setInt(stopBits.rawValue, for: "StopBits", in: "Mac")
        ini.setInt(lockSerial ? 1 : 0, for: "LockSerial", in: "Mac")
        ini.setInt(connectTimeout, for: "ConnectTimeout", in: "Mac")
        ini["Mac", "MonitorIP"] = monitorIP
        ini.setInt(monitorUsesPrinterIP ? 1 : 0, for: "MonitorUsesPrinterIP", in: "Mac")
        ini["Mac", "USBLocation"] = usbLocation
        ini["Mac", "DriverQueue"] = driverQueue
        ini.setInt(copies, for: "Copies", in: "Mac")
        ini.setInt(cycle, for: "Cycle", in: "Mac")
        ini.setInt(gs8LStandardLength ? 1 : 0, for: "GS8LStandardLength", in: "Mac")
        return ini
    }

    /// Stored switch byte of a DIP dialog (`P76ESW`, `P58SW`, `P80SW`).
    public func dipSwitch(for dip: DIPModel) -> UInt8 {
        switch dip {
        case .p76e: return p76eSwitch
        case .p58: return p58Switch
        case .p80: return p80Switch
        }
    }

    /// Store a DIP dialog's switch byte. Call only after the printer accepted it.
    public mutating func setDIPSwitch(_ value: UInt8, for dip: DIPModel) {
        switch dip {
        case .p76e: p76eSwitch = value
        case .p58: p58Switch = value
        case .p80: p80Switch = value
        }
    }

    /// The QR dialog with the stored ECC level and scale.
    public var qrTest: QRTest {
        var qr = QRTest()
        if let i = POSOptions.qrErrorCorrection.firstIndex(of: qrECCLevel) { qr.eccIndex = i }
        if let s = Int(qrScale), POSOptions.qrScales.contains(s) { qr.scale = s }
        return qr
    }

    /// Store the QR dialog's ECC level and scale, as Generate does.
    public mutating func storeQR(_ qr: QRTest) {
        qrECCLevel = POSOptions.qrErrorCorrection[max(0, min(3, qr.eccIndex))]
        qrScale = String(qr.scale)
    }

    /// The InputBox converter; falls back to GBK when macOS lacks the code page.
    public var encoding: PrinterTextEncoding { PrinterTextEncoding.windowsCodePage(codePage) ?? .gbk }

    /// Serial line settings for the current values (unsupported options fall back to 8N1 equivalents).
    public var serialConfiguration: SerialConfiguration {
        let parity: SerialConfiguration.Parity
        switch self.parity {
        case .odd: parity = .odd
        case .even: parity = .even
        default: parity = .none
        }
        return SerialConfiguration(baud: baudRate, dataBits: max(5, min(8, dataBits)), parity: parity,
                                   stopBits: stopBits == .two ? 2 : 1, flow: flowControl.serialFlow, dtr: true)
    }

    /// Fixed USB location, nil for the first available printer.
    public var usbLocationID: UInt32? {
        let hex = usbLocation.split(separator: "/").first.map(String.init) ?? ""
        return hex.isEmpty ? nil : UInt32(hex, radix: 16)
    }

    /// USB interface number of the fixed location.
    public var usbInterface: UInt8? {
        let parts = usbLocation.split(separator: "/")
        return parts.count == 2 ? UInt8(parts[1]) : nil
    }

    /// Target of the current port.
    public var target: POSTarget? {
        switch port {
        case .com: return serialPath.isEmpty ? nil : .serial(path: serialPath, configuration: serialConfiguration)
        case .usb: return .usb(locationID: usbLocationID, interfaceNumber: usbInterface)
        case .net:
            return IPv4Octets(printerIP) == nil ? nil
                : .net(host: printerIP, port: LANTools.printPort, connectTimeout: .seconds(connectTimeout))
        }
    }

    /// IP polled by the Net Monitor.
    public var effectiveMonitorIP: String { monitorUsesPrinterIP ? printerIP : monitorIP }

    // MARK: Files

    /// `~/Library/Application Support/POS Printer Test/Printer.ini`.
    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("POS Printer Test", isDirectory: true).appendingPathComponent("Printer.ini")
    }

    /// Load a file; a missing file gives the defaults.
    public static func load(from url: URL = POSSettings.defaultURL) -> POSSettings {
        guard let data = try? Data(contentsOf: url) else { return POSSettings() }
        return POSSettings(data: data)
    }

    /// Bytes for disk: GBK (the Windows tool's ANSI code page) when every value fits, else UTF-8.
    public func fileData() throws -> Data {
        let doc = ini
        if let gbk = try? doc.data(encoding: .gbk) { return gbk }
        return try doc.data(encoding: .utf8)
    }

    /// Save atomically, creating the folder.
    public func save(to url: URL = POSSettings.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileData().write(to: url, options: .atomic)
    }
}
