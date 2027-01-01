import Foundation
import PrinterKit

/// Black mark dialog (181) values and commands (§3.2).
public struct BlackMark: Equatable, Sendable {
    /// Offset direction radio: 0 feed direction, 1 back direction.
    public enum Direction: UInt8, CaseIterable, Sendable {
        /// 进纸方向.
        case feed = 0
        /// 退纸方向.
        case back = 1

        var chinese: String { self == .feed ? "进纸" : "退纸" }
    }

    /// Unit conversion: POS-58/80 use 8 units per mm; the 76BM variant uses 0.176 mm units.
    public enum Units: Equatable, Sendable {
        /// n = mm × 8.
        case standard
        /// The P76 formula, opened with "Set 76 BlackMark".
        case p76
    }

    /// `BLMLCUT`: cut-tear offset from the mark, 0…1000 mm.
    public var cutOffset = 20
    /// `BLMPRTCUT`: print start to cut-tear position, mm.
    public var printStart = 20
    /// `BLMMAX`: mark-to-mark length, 50…500 mm.
    public var maxLength = 300
    /// `BLMWITCH`: maximum mark width, 3…30 mm.
    public var maxWidth = 10
    /// Direction radio (not persisted by the original).
    public var direction: Direction = .feed
    /// Unit conversion.
    public var units: Units = .standard

    /// Defaults of the original.
    public init() {}

    /// `BLMLCUT` and `BLMPRTCUT` range in mm.
    public static let offsetRange = 0...1000
    /// `BLMMAX` range in mm, as the dialog validates it.
    public static let maxLengthRange = 50...500
    /// `BLMWITCH` range in mm.
    public static let maxWidthRange = 3...30

    /// P76 unit in mm: the double at 0x580118 in the original binary.
    static let p76Unit = 0.176

    static let vendor = POSCommand.vendor
    static let header = Data([0x80, 0x04, 0x05, 0x06])

    /// Black mark ON (`ctl 1023`): `1F 1B 1F 80 04 05 06 44`.
    public static let on = vendor + header + Data([0x44])
    /// Black mark OFF (`ctl 1014`): `1F 1B 1F 80 04 05 06 66 00`.
    public static let off = vendor + header + Data([0x66, 0x00])

    static func le(_ value: Int) -> Data { Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]) }

    /// Max length (`ctl 1067`): `1F 1B 1F 81 04 05 06 lo hi 00`, value = mm × 8.
    public func maxLengthCommand() throws -> Data {
        try POSCommand.check("BLMMAX", maxLength, Self.maxLengthRange)
        return Self.vendor + Data([0x81, 0x04, 0x05, 0x06]) + Self.le(maxLength * 8) + Data([0x00])
    }

    /// Max width (`ctl 1025`): `1F 1B 1F 82 04 05 06 lo hi 00`, value = mm × 8.
    public func maxWidthCommand() throws -> Data {
        try POSCommand.check("BLMWITCH", maxWidth, Self.maxWidthRange)
        return Self.vendor + Data([0x82, 0x04, 0x05, 0x06]) + Self.le(maxWidth * 8) + Data([0x00])
    }

    /// Cut offset in printer units.
    public func cutOffsetUnits() throws -> Int {
        try POSCommand.check("BLMLCUT", cutOffset, Self.offsetRange)
        switch units {
        case .standard: return cutOffset * 8
        case .p76:
            try POSCommand.check("BLMMAX", maxLength, Self.maxLengthRange)
            let mm = cutOffset <= 45 ? Double(45 - cutOffset) : Double(maxLength - cutOffset + 45)
            let n = Int(mm / Self.p76Unit)
            guard (0...0xFFFF).contains(n) else { throw POSError.outOfRange(field: "BLMLCUT", value: cutOffset, range: 0...(maxLength + 45)) }
            return n
        }
    }

    /// Print-start offset in printer units.
    public func printStartUnits() throws -> Int {
        try POSCommand.check("BLMPRTCUT", printStart, Self.offsetRange)
        switch units {
        case .standard: return printStart * 8
        case .p76: return Int(Double(printStart + 20) / Self.p76Unit)
        }
    }

    /// Cut offset (`ctl 1015`): `1D 28 46 04 00 02 dir nL nH 00`.
    public func cutOffsetCommand() throws -> Data {
        Data([0x1D, 0x28, 0x46, 0x04, 0x00, 0x02, direction.rawValue]) + Self.le(try cutOffsetUnits()) + Data([0x00])
    }

    /// Print-start offset (`ctl 1018`): `1D 28 46 04 00 01 dir nL nH 00`. The original's
    /// carry of the cut offset's high byte is not reproduced.
    public func printStartCommand() throws -> Data {
        Data([0x1D, 0x28, 0x46, 0x04, 0x00, 0x01, direction.rawValue]) + Self.le(try printStartUnits()) + Data([0x00])
    }

    static func gbkLine(_ text: String, length: Int) -> Data {
        ((try? PrinterTextEncoding.gbk.encode(text)) ?? Data(text.utf8)).fixedLength(length)
    }

    /// Feed to next print position test (`ctl 1017`).
    public func feedToNextPrintTest() -> [Data] {
        [Data([0x1D, 0x0C]),
         Self.gbkLine("          下一个打印在此处！\n", length: 42),
         Self.gbkLine("           距切撕纸处 \(printStart) mm\n", length: 40)]
    }

    /// Feed to next cut position test (`ctl 1016`).
    public func feedToNextCutTest() -> [Data] {
        [Self.gbkLine("      走纸到下一个切纸位置处切纸测试\n", length: 40),
         Self.gbkLine("           距黑标(\(direction.chinese)方向)处 \(cutOffset) mm\n", length: 40),
         Data([0x0A, 0x1D, 0x56, 0x01])]
    }

    /// Print a ticket test (`ctl 1083`).
    public func printTicketTest() -> [Data] {
        [Data([0x1D, 0x0C]),
         Self.gbkLine("    从此处位置开始打印,距切撕纸处 \(printStart) mm\n", length: 50),
         Self.gbkLine("    切纸位置: 距黑标(\(direction.chinese)方向)处 \(cutOffset) mm\n", length: 50),
         Data([0x1D, 0x56, 0x30])]
    }
}
