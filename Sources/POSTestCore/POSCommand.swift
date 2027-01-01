import Foundation
import PrinterKit

/// Validation failures of POS Printer Test commands. The app maps each case to a localized message.
public enum POSError: Error, Equatable, Sendable {
    /// The text or hex content to send is empty ("The input data is empty!").
    case emptyInput
    /// The hex content has an invalid token ("Hexadecimal character input Error!").
    case invalidHex
    /// A text could not be encoded in the selected code page.
    case unencodable(codePage: Int)
    /// A numeric value is outside its allowed range.
    case outOfRange(field: String, value: Int, range: ClosedRange<Int>)
    /// An IPv4 address is not four decimal octets.
    case invalidAddress(String)
    /// No bitmap is loaded ("Please open the bitmap!").
    case noBitmap
    /// The bitmap could not be decoded ("Load Bitmap Fail!").
    case bitmapLoadFailed
    /// The raster width is smaller than the selected print width.
    case bitmapNarrowerThanPrintWidth(width: Int, required: Int)
    /// The image is too large for the command's length fields.
    case bitmapTooLarge
    /// kc1 must be 32…126 ("kc1 must be >=32, and <127").
    case invalidKeyCode
    /// No multi-logo path was given ("please select a picture!").
    case noPictures
    /// A multi-logo file does not exist ("file is not exist!").
    case fileMissing(String)
    /// A Wi-Fi command is shorter than three characters ("input cmd is too short!").
    case commandTooShort
    /// The PC is on another subnet than the printer (Set New IP over NET).
    case subnetMismatch(local: String, printer: String)
    /// No device was selected in the Auto Set IP list.
    case noDeviceSelected
}

/// A four-octet IPv4 address in display order (a.b.c.d).
public struct IPv4Octets: Hashable, Sendable, CustomStringConvertible {
    /// The octets a, b, c, d.
    public let octets: [UInt8]

    /// Construct from four octets.
    public init(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) { octets = [a, b, c, d] }

    /// Parse dotted decimal. Returns nil unless there are exactly four octets 0…255.
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var values: [UInt8] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), let v = UInt8(part) else { return nil }
            values.append(v)
        }
        octets = values
    }

    /// Construct from raw bytes (exactly four).
    public init?(bytes: Data) {
        guard bytes.count == 4 else { return nil }
        octets = Array(bytes)
    }

    /// Parse or throw ``POSError/invalidAddress(_:)``.
    public static func parse(_ text: String) throws -> IPv4Octets {
        guard let value = IPv4Octets(text) else { throw POSError.invalidAddress(text) }
        return value
    }

    /// The four bytes in display order.
    public var data: Data { Data(octets) }
    /// Dotted decimal form.
    public var description: String { octets.map(String.init).joined(separator: ".") }

    /// True when the first three octets match (the original's subnet test).
    public func sharesSubnet24(with other: IPv4Octets) -> Bool { octets.prefix(3) == other.octets.prefix(3) }
}

/// Every fixed or computed byte sequence of POS Printer Test V3.5C.
///
/// Each function returns exactly the bytes of one original send call; functions that
/// return `[Data]` correspond to several consecutive send calls.
public enum POSCommand {
    static let vendor = Data([0x1F, 0x1B, 0x1F])

    static func check(_ field: String, _ value: Int, _ range: ClosedRange<Int>) throws {
        guard range.contains(value) else { throw POSError.outOfRange(field: field, value: value, range: range) }
    }

    // MARK: Main window (§2.2, §2.3, §2.4)

    /// Cut Paper (`ctl 1027`): `1D 56 42 00 0A 0A 00`.
    public static let cutPaper = Data([0x1D, 0x56, 0x42, 0x00, 0x0A, 0x0A, 0x00])
    /// Open cash drawer (`ctl 1026`): `1B 70 00 1E FF 00`.
    public static let openCashDrawer = Data([0x1B, 0x70, 0x00, 0x1E, 0xFF, 0x00])
    /// Print self test page (`ctl 1086`): `1F 1B 1F 67 00`.
    public static let selfTest = vendor + Data([0x67, 0x00])
    /// Restore factory (`ctl 1087`): `1F 1B 1F 11 11 00`.
    public static let restoreFactory = vendor + Data([0x11, 0x11, 0x00])
    /// AutoSend payload when CutPaper (`ctl 1084`) is checked: `1D 56 01 0A 0A`.
    public static let autoSendCut = Data([0x1D, 0x56, 0x01, 0x0A, 0x0A])

    /// DHCP Open / DHCP Close (`ctl 1029` / `ctl 1032`), including the fixed
    /// 192.168.123.100/24 fallback configuration that the original always sends.
    public static func dhcp(enabled: Bool) -> Data {
        vendor + Data([0x91, 0x00, 0x49, 0xFA, enabled ? 1 : 0, 0x5A,
                       0xC0, 0xA8, 0x7B, 0x64, 0xFF, 0xFF, 0xFF, 0x00, 0xC0, 0xA8, 0x7B, 0x01])
    }

    /// Set New IP on a COM or USB port: `1F 1B 1F 91 00 49 50 n0 n1 n2 n3`.
    public static func setIPOverPort(_ ip: IPv4Octets) -> Data { vendor + Data([0x91, 0x00, 0x49, 0x50]) + ip.data }

    /// Set New IP over NET, sent to PrinterIP:4000: `1F 1B 1F 22 n0 n1 n2 n3`. Also Net Settings "Set IP".
    public static func setIP(_ ip: IPv4Octets) -> Data { vendor + Data([0x22]) + ip.data }

    /// New ID over NET, sent to PrinterIP:4000: `1F 1B 1F 33 b0 b1 b2 b3 00`.
    public static func newIDOverAdmin(_ id: IPv4Octets) -> Data { vendor + Data([0x33]) + id.data + Data([0x00]) }

    /// New ID on a COM or USB port: `1F 1B 1F 91 00 49 44 00 77 b0 b1 b2 b3`.
    /// The original built these bytes and then aborted before sending them.
    public static func newIDOverPort(_ id: IPv4Octets) -> Data {
        vendor + Data([0x91, 0x00, 0x49, 0x44, 0x00, 0x77]) + id.data
    }

    /// Traditional (`ctl 1028`): the raw Big5 sample of the model, then the main cut.
    public static func traditional(_ model: PrinterModel) throws -> [Data] {
        [try POSSamples.traditional(model), cutPaper]
    }

    // MARK: Advanced (§3.1)

    /// P76 Set Delta (`ctl 1014`): `02 04 80 i 00`, i = 0…15.
    public static func setDelta(_ index: Int) throws -> Data {
        try check("Delta", index, 0...15)
        return Data([0x02, 0x04, 0x80, UInt8(index), 0x00])
    }

    /// P76 Print H (`ctl 1015`): `02 03 80 00`.
    public static let printH = Data([0x02, 0x03, 0x80, 0x00])

    /// P76 density (`ctl 1016`): LIGHT/NORMAL/DARK → `33`/`55`/`77`.
    public static func p76Density(_ index: Int) throws -> Data {
        try check("P76 density", index, 0...2)
        return vendor + Data([0x60, 0x04, 0x05, 0x06, [0x33, 0x55, 0x77][index], 0x0A, 0x00])
    }

    /// P76 buzzer (`ctl 1025`): ON → `08`, OFF → `06`.
    public static func buzzer(on: Bool) -> Data {
        vendor + Data([0x42, 0x65, 0x65, 0x70, on ? 0x08 : 0x06, 0x0A, 0x00])
    }

    /// Set printer code page (`ctl 1017`): `1F 1B 1F FF n 0A 00`.
    public static func setPrinterCodePage(_ page: PrinterCodePage) -> Data {
        vendor + Data([0xFF, page.number, 0x0A, 0x00])
    }

    /// Print the code page table (`ctl 1018`): four sends, font B block then font A block.
    public static var printCodePageTable: [Data] {
        let block = Data([0x0D, 0x0A, 0x1B, 0x40, 0x1C, 0x2E, 0x1B, 0x21, 0x00]) + Data(0x80...0xFF)
            + Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x0A, 0x1B, 0x40, 0x1D, 0x56, 0x41, 0x48, 0x1C, 0x26, 0x00])
        return [Data([0x1B, 0x4D, 0x01]), block, Data([0x1B, 0x4D, 0x00]), block]
    }

    /// Barcode test (`ctl 1067`). `height` is the value shown in the combo (1…255);
    /// the original sent the combo index (one less), see the deviations document.
    public static func barcodeTest(_ symbology: BarcodeSymbology, height: Int) throws -> Data {
        try check("Barcode height", height, 1...255)
        let data = Data(symbology.testData.utf8)
        var out = Data([0x1B, 0x40, 0x1B, 0x61, 0x01, 0x1D, 0x48, 0x00, 0x1D, 0x77, symbology.moduleWidth,
                        0x1D, 0x68, UInt8(height), 0x1D, 0x6B, symbology.typeByte, UInt8(data.count)])
        out += data + Data(symbology.label.utf8) + Data([0x0A, 0x0A, 0x1B, 0x40, 0x00])
        return out
    }

    /// P80 black-mark sensitivity (`ctl 1027`). Levels are the combo values 1…24.
    /// With SensH checked a second send sets the high sensitivity.
    public static func sensitivity(level: Int, high: Int?) throws -> [Data] {
        try check("Sensitivity", level, 1...24)
        var sends = [vendor + Data([0x83, 0x04, 0x05, 0x06, 0x30, UInt8(level)])]
        if let high {
            try check("Sensitivity H", high, 1...24)
            sends.append(vendor + Data([0x83, 0x04, 0x05, 0x06, 0x31, UInt8(high)]))
        }
        return sends
    }

    /// Printer serial baud rate (`ctl 1035`): index into 9600/19200/38400/115200.
    public static func printerBaudRate(index: Int) throws -> Data {
        try check("Baud rate", index, 0...3)
        return vendor + Data([0xBE, UInt8(index), 0x0A, 0x00])
    }

    /// USB mode (`ctl 1033` / `ctl 1034`): printer class or virtual COM.
    public static func usbMode(virtualCOM: Bool) -> Data { vendor + Data([0xB8, 0x13, 0x14, virtualCOM ? 1 : 0, 0x00]) }

    /// USB serial number (`ctl 1052` Fix / `ctl 1053` Random).
    public static func usbSerialNumber(fixed: Bool) -> Data { vendor + Data([0xFB, 0x01, 0x02, fixed ? 1 : 0]) }

    /// Cut with beep (`ctl 1039`): ON → `01`, OFF → `00`.
    public static func cutWithBeep(on: Bool) -> Data { vendor + Data([0xE0, 0x13, 0x14, on ? 1 : 0, 0x04, 0x02, 0x03]) }

    /// Paper width (`ctl 1042`): index into 48…80 mm.
    public static func paperWidth(index: Int) throws -> Data {
        try check("Width", index, 0...7)
        return vendor + Data([0xE1, 0x13, 0x14, [0x03, 0x04, 0x05, 0x06, 0x07, 0x00, 0x01, 0x02][index]])
    }

    /// Close-lid action (`ctl 1044`): index 0…2.
    public static func closeLid(index: Int) throws -> Data {
        try check("Close lid", index, 0...2)
        return vendor + Data([0xFC, 0x01, 0x02, UInt8(index)])
    }

    /// Print density (`ctl 1046`): level 1…8.
    public static func density(level: Int) throws -> Data {
        try check("Density", level, 1...8)
        return vendor + Data([0x13, 0x14, UInt8(level)])
    }

    /// Sound-and-light alarm (`ctl 1048`): mode 0…2 and two 16-bit big-endian timeouts in seconds.
    public static func alarm(mode: Int, takeTimeout: Int, alarmTimeout: Int) throws -> Data {
        try check("Alarm mode", mode, 0...2)
        try check("Take paper timeout", takeTimeout, 0...0xFFFF)
        try check("Alarm timeout", alarmTimeout, 0...0xFFFF)
        return vendor + Data([0xA0, UInt8(mode), UInt8(takeTimeout >> 8), UInt8(takeTimeout & 0xFF),
                              UInt8(alarmTimeout >> 8), UInt8(alarmTimeout & 0xFF)])
    }

    /// Printer font language (`ctl 1054`): index 0…3.
    public static func fontLanguage(index: Int) throws -> Data {
        try check("Language", index, 0...3)
        return vendor + Data([0x46, 0x4F, 0x4E, 0x54, UInt8(index)])
    }

    /// Replay (`ctl 1056`): ON → `55`, OFF → `33`.
    public static func replay(on: Bool) -> Data { vendor + Data([0xF4, 0x11, 0x22, 0x33, on ? 0x55 : 0x33]) }

    // MARK: Paper saving (§3.13)

    /// Paper-saving functions of dialog 208, in group order.
    public enum PaperSaving: UInt8, CaseIterable, Sendable {
        /// Delete blank lines at the top (value 0 off, 1 on).
        case topBlank = 0
        /// Scale down blank lines in the middle (percent).
        case middleBlank = 1
        /// Scale down line spacing (percent).
        case lineSpacing = 2
        /// Scale down barcode height (percent).
        case barcodeHeight = 3
    }

    /// Apply to Printer: `1F 1B 1F 00 0A fn val`. For ``PaperSaving/topBlank`` the
    /// index is 0 (off) or 1 (on); for the others it selects 0/25/50/75 %.
    public static func paperSaving(_ function: PaperSaving, index: Int) throws -> Data {
        if function == .topBlank {
            try check("Top blank", index, 0...1)
            return vendor + Data([0x00, 0x0A, 0x00, UInt8(index)])
        }
        try check("Compression", index, 0...3)
        return vendor + Data([0x00, 0x0A, function.rawValue, UInt8(index * 25)])
    }

    // MARK: DIP switches (§3.8)

    /// DIP Set for every model: `1F 1B 1F BF sw 00`.
    public static func dipSwitch(_ value: UInt8) -> Data { vendor + Data([0xBF, value, 0x00]) }
}
