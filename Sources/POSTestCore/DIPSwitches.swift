import Foundation

/// A radio group of a DIP-switch dialog and how it maps to bits of the switch byte.
public struct DIPGroup: Identifiable, Sendable, Equatable {
    /// How the group is encoded.
    public enum Kind: Sendable, Equatable {
        /// One bit. `values[i]` is the bit value written for option `i`.
        case bit(Int, values: [Bool])
        /// P76E characters per line (bit 7). Labels depend on the 58 mm bit (bit 6);
        /// option 0 (40/33 or 30/25 CPL) writes 1, option 1 writes 0.
        case p76CharsPerLine
        /// P80 serial baud rate in bits 7…6.
        case p80Baud
    }

    /// Stable identifier, the English group caption.
    public let id: String
    /// Original Chinese group caption.
    public let chineseTitle: String
    /// Encoding of the group.
    public let kind: Kind
    /// Option labels when they do not depend on other bits.
    let fixedLabels: [String]

    /// Option labels for the given switch byte.
    public func labels(in byte: UInt8) -> [String] {
        switch kind {
        case .p76CharsPerLine: return byte & 0x40 == 0 ? ["40/33CPL", "42/35CPL"] : ["30/25CPL", "33/27CPL"]
        case .p80Baud: return ["9600", "19200", "38400", "115200"]
        case .bit: return fixedLabels
        }
    }

    /// Selected option index decoded from the switch byte.
    public func selection(in byte: UInt8) -> Int {
        switch kind {
        case .bit(let bit, let values):
            let set = byte & (1 << UInt8(bit)) != 0
            return values.firstIndex(of: set) ?? 0
        case .p76CharsPerLine:
            return byte & 0x80 != 0 ? 0 : 1
        case .p80Baud:
            return [0b01, 0b00, 0b11, 0b10].firstIndex(of: (byte >> 6) & 0b11) ?? 0
        }
    }

    /// The switch byte with this group set to `selection`.
    public func apply(_ selection: Int, to byte: UInt8) -> UInt8 {
        switch kind {
        case .bit(let bit, let values):
            let mask = UInt8(1) << UInt8(bit)
            let value = values[max(0, min(values.count - 1, selection))]
            return value ? byte | mask : byte & ~mask
        case .p76CharsPerLine:
            return selection == 0 ? byte | 0x80 : byte & 0x7F
        case .p80Baud:
            let bits: [UInt8] = [0b01, 0b00, 0b11, 0b10]
            return (byte & 0x3F) | (bits[max(0, min(3, selection))] << 6)
        }
    }
}

/// The three DIP-switch dialogs (§3.8). Every Set sends `1F 1B 1F BF sw 00`
/// and stores the byte in `[SET]` under ``iniKey``.
public enum DIPModel: String, CaseIterable, Sendable, Identifiable {
    /// P76E (dialog 185).
    case p76e
    /// P58 (dialog 188).
    case p58
    /// P80 (dialog 189).
    case p80

    /// Unique identifier.
    public var id: String { rawValue }

    /// Dialog caption.
    public var title: String {
        switch self {
        case .p76e: return "P76 DIP"
        case .p58: return "P58 DIP"
        case .p80: return "P80 DIP"
        }
    }

    /// Printer.ini key in `[SET]`.
    public var iniKey: String {
        switch self {
        case .p76e: return "P76ESW"
        case .p58: return "P58SW"
        case .p80: return "P80SW"
        }
    }

    /// Radio groups in dialog order.
    public var groups: [DIPGroup] {
        func bit(_ id: String, _ zh: String, _ bit: Int, _ labels: [String], inverted: Bool = false) -> DIPGroup {
            DIPGroup(id: id, chineseTitle: zh, kind: .bit(bit, values: inverted ? [true, false] : [false, true]),
                     fixedLabels: labels)
        }
        switch self {
        case .p76e:
            return [
                bit("Black mark mode", "黑标模式", 0, ["OFF", "ON"]),
                bit("Cutter select", "切刀选择", 1, ["OFF", "ON"]),
                bit("Cutter mode", "切刀模式", 2, ["Partial", "Full"]),
                bit("Unidirectional", "单向选择", 3, ["OFF", "ON"]),
                bit("Double-byte code", "双字节代码", 4, ["ON", "OFF"]),
                bit("58 mm paper", "纸宽58MM选择", 6, ["OFF", "ON"]),
                DIPGroup(id: "Characters per line", chineseTitle: "每行打印字符数", kind: .p76CharsPerLine, fixedLabels: []),
            ]
        case .p58:
            return [
                bit("Select cutter", "切刀选择", 0, ["OFF", "ON"]),
                bit("Cutter mode", "切刀模式", 2, ["Partial", "Full"]),
                bit("Print density", "打印浓度", 5, ["Light", "Dark"]),
                bit("Select beeper", "蜂鸣器", 6, ["No", "Yes"]),
                bit("Cutter with drawer", "切刀联动钱箱", 7, ["No", "Yes"]),
            ]
        case .p80:
            return [
                bit("Select cutter", "切刀选择", 0, ["YES", "NO"]),
                bit("Select beeper", "蜂鸣器", 1, ["NO", "YES"]),
                bit("Print density", "打印浓度", 2, ["Set(1-8)", "default"]),
                bit("Chinese mode", "中文模式", 3, ["YES", "NO"]),
                bit("Character per line", "每行字符数", 4, ["48/64", "42/56"]),
                bit("Cutter with drawer", "切刀联动钱箱", 5, ["NO", "YES"]),
                DIPGroup(id: "Serial baudrate", chineseTitle: "串口波特率", kind: .p80Baud, fixedLabels: []),
            ]
        }
    }

    /// Bits that are always written as zero (P76E bit 5; P58 bits 1, 3 and 4).
    public var reservedMask: UInt8 {
        switch self {
        case .p76e: return 0x20
        case .p58: return 0x1A
        case .p80: return 0x00
        }
    }

    /// Encode one selection per group, starting from an all-zero byte.
    public func encode(_ selections: [Int]) -> UInt8 {
        var byte: UInt8 = 0
        for (group, selection) in zip(groups, selections) { byte = group.apply(selection, to: byte) }
        return byte & ~reservedMask
    }

    /// Decode the selections of every group.
    public func decode(_ byte: UInt8) -> [Int] { groups.map { $0.selection(in: byte) } }

    /// Set command for this switch byte.
    public func command(_ byte: UInt8) -> Data { POSCommand.dipSwitch(byte & ~reservedMask) }

    /// Printer.ini representation: the signed integer of the switch byte.
    public static func iniValue(_ byte: UInt8) -> String { String(Int8(bitPattern: byte)) }

    /// Parse a Printer.ini value, accepting signed (−128…127) and unsigned (0…255) forms.
    public static func byte(fromINI text: String?) -> UInt8 {
        guard let text, let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return 0 }
        if (-128...(-1)).contains(value) { return UInt8(bitPattern: Int8(value)) }
        return UInt8(clamping: value)
    }
}
