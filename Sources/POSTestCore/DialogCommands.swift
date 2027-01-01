import Foundation
import PrinterKit

/// 2D barcode dialog (182): native QR commands and the local preview (§3.7).
public struct QRTest: Equatable, Sendable {
    /// Data edit (`ctl 1020`).
    public var text = "Welcome pos test"
    /// ECC combo index: 7, 15, 25, 30 %.
    public var eccIndex = 0
    /// Module size 1…16 (combo default "7").
    public var scale = 7
    /// Cut checkbox (`ctl 1024`).
    public var cut = false

    /// Defaults of the original dialog.
    public init() {}

    /// Error correction of the local preview matching ``eccIndex``.
    public var previewCorrection: QRCodeImage.ErrorCorrection {
        [.low, .medium, .quartile, .high][max(0, min(3, eccIndex))]
    }

    /// ECC byte per combo index, as written by @403a10. The original wrote the hexadecimal
    /// values 0x48…0x51, not the decimal 48…51 (0x30…0x33) of the ESC/POS function.
    static let eccBytes: [UInt8] = [0x48, 0x49, 0x50, 0x51]

    /// Send (`ctl 1015`): four writes (module size, ECC, store with trailing NUL, print).
    public func commands(encoding: PrinterTextEncoding) throws -> [Data] {
        guard !text.isEmpty else { throw POSError.emptyInput }
        try POSCommand.check("Scale", scale, 1...16)
        try POSCommand.check("ECC", eccIndex, 0...3)
        let payload: Data
        do { payload = try encoding.encode(text, unmappable: .fail) } catch {
            throw POSError.unencodable(codePage: encoding.codePage)
        }
        let length = payload.count + 1
        guard length <= 0xFFFF else { throw POSError.outOfRange(field: "QR", value: payload.count, range: 1...0xFFFE) }
        let print = cut ? Data([0x1D, 0x28, 0x6B, 0x30, 0x81, 0x1B, 0x4A, 0xFA, 0x1D, 0x56, 0x01])
                        : Data([0x1D, 0x28, 0x6B, 0x30, 0x81, 0x1B, 0x4A, 0xC8])
        return [
            Data([0x1B, 0x40, 0x0A, 0x1D, 0x28, 0x6B, 0x30, 0x67, UInt8(scale)]),
            Data([0x1D, 0x28, 0x6B, 0x30, 0x69, Self.eccBytes[eccIndex]]),
            Data([0x1D, 0x28, 0x6B, 0x30, 0x80, UInt8(length & 0xFF), UInt8(length >> 8)]) + payload + Data([0x00]),
            print,
        ]
    }

    /// Generate (`ctl 1017`): a local preview bitmap. Nothing is sent.
    public func preview(encoding: PrinterTextEncoding) throws -> MonoBitmap {
        guard !text.isEmpty else { throw POSError.emptyInput }
        let payload = (try? encoding.encode(text, unmappable: .fail)) ?? Data(text.utf8)
        return try QRCodeImage.make(payload, errorCorrection: previewCorrection, moduleScale: max(1, min(16, scale)), quietZone: 2)
    }
}

/// Queuing ticket dialog (210) (§3.14).
public struct QueuingTicket: Equatable, Sendable {
    /// Initial value (`ctl 1210`), the first number printed.
    public var initialValue = 1
    /// Date picker (`ctl 1274`).
    public var date = Date()
    /// Copies 1 or 2 (`ctl 1007`).
    public var copies = 1
    /// Ticket text (`ctl 1023`).
    public var text = "PLEASE WAIT FOR YOUR SERVICE SOON"

    /// Defaults of the original dialog.
    public init() {}

    static func bcd(_ value: Int) -> UInt8 { UInt8((value / 10) << 4 | value % 10) }

    /// Set (`ctl 1212`): enable, copies, template; one write of 73 + text bytes.
    public func setCommand(encoding: PrinterTextEncoding, calendar: Calendar = Calendar(identifier: .gregorian)) throws -> Data {
        try POSCommand.check("Initial value", initialValue, 1...0x10000)
        try POSCommand.check("Copies", copies, 1...2)
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 2000
        try POSCommand.check("Year", year, 2000...2099)
        let body: Data
        do { body = try encoding.encode(text, unmappable: .fail) } catch {
            throw POSError.unencodable(codePage: encoding.codePage)
        }
        let n = initialValue - 1
        let v = POSCommand.vendor
        var out = v + Data([0x84, 0x01, 0x01, UInt8(n & 0xFF), UInt8(n >> 8), 0x01,
                            Self.bcd(year - 2000), Self.bcd(parts.month ?? 1), Self.bcd(parts.day ?? 1), 0x00])
        out += v + Data([0x84, 0x05, UInt8(copies)])
        out += v + Data([0x84, 0x02])
        out += Data([0x1B, 0x40, 0x1B, 0x21, 0x08, 0x1B, 0x61, 0x01]) + body
        out += Data([0x0A, 0x0A, 0x1D, 0x21, 0x66]) + Data("@cnt".utf8) + Data([0x1B, 0x4A, 0xFF, 0x0A, 0x1D, 0x21, 0x00,
                                                                               0x1B, 0x21, 0x20]) + Data("@date".utf8)
        out += Data([0x1B, 0x4A, 0xFF, 0x1B, 0x4A, 0x30, 0x1D, 0x56, 0x00]) + Data("@end".utf8) + Data([0, 0, 0, 0])
        return out
    }

    /// Queuing off (`ctl 1213`): `1F 1B 1F 84 01 00 00 00 01 15 11 19 00`.
    public static let offCommand = POSCommand.vendor + Data([0x84, 0x01, 0x00, 0x00, 0x00, 0x01, 0x15, 0x11, 0x19, 0x00])
}

/// Net Settings dialog (186) (§3.9). Commands go over the current port.
public struct NetSettings: Equatable, Sendable {
    /// `IPADDR`.
    public var ip = "192.168.123.100"
    /// `MASK`.
    public var mask = "255.255.255.0"
    /// `GATE`.
    public var gateway = "192.168.123.1"
    /// `SSID`.
    public var ssid = "Printer001"
    /// `KEY`.
    public var key = "Printer001"
    /// `KEYT` index into ``POSOptions/wifiKeyTypes``.
    public var keyType = POSOptions.defaultWifiKeyType
    /// WIFI CMD combo text.
    public var command = POSOptions.wifiCommands[0]

    /// Defaults of the original dialog.
    public init() {}

    static let v = POSCommand.vendor

    func wifi(_ encoding: PrinterTextEncoding) throws -> Data {
        try POSCommand.check("Key type", keyType, 0...(POSOptions.wifiKeyTypes.count - 1))
        do {
            return Data([UInt8(keyType)]) + (try encoding.encode(ssid, unmappable: .fail)) + Data([0x00])
                + (try encoding.encode(key, unmappable: .fail)) + Data([0x00])
        } catch { throw POSError.unencodable(codePage: encoding.codePage) }
    }

    /// Set IP (`ctl 1190`): `1F 1B 1F 22 ip4`.
    public func setIPCommand() throws -> Data { POSCommand.setIP(try IPv4Octets.parse(ip)) }
    /// Set mask (`ctl 1191`): `1F 1B 1F B0 mask4`.
    public func setMaskCommand() throws -> Data { Self.v + Data([0xB0]) + (try IPv4Octets.parse(mask)).data }
    /// Set gateway (`ctl 1192`): `1F 1B 1F B1 gw4`.
    public func setGatewayCommand() throws -> Data { Self.v + Data([0xB1]) + (try IPv4Octets.parse(gateway)).data }

    /// Set all three (`ctl 1193`): `1F 1B 1F B2 ip4 mask4 gw4`.
    public func setAddressCommand() throws -> Data {
        Self.v + Data([0xB2]) + (try IPv4Octets.parse(ip)).data + (try IPv4Octets.parse(mask)).data
            + (try IPv4Octets.parse(gateway)).data
    }

    /// WiFi set (`ctl 1022`): `1F 1B 1F B3 keytype SSID 00 KEY 00`.
    public func wifiCommand(encoding: PrinterTextEncoding) throws -> Data { Self.v + Data([0xB3]) + (try wifi(encoding)) }

    /// Set all (`ctl 1196`): `1F 1B 1F B4 ip4 mask4 gw4 keytype SSID 00 KEY 00`.
    public func setAllCommand(encoding: PrinterTextEncoding) throws -> Data {
        Self.v + Data([0xB4]) + (try IPv4Octets.parse(ip)).data + (try IPv4Octets.parse(mask)).data
            + (try IPv4Octets.parse(gateway)).data + (try wifi(encoding))
    }

    /// CMD Set (`ctl 1023`): `1F 1B 1F 00 00 01 AA 22 cmd 22`. Commands shorter than three characters are rejected.
    public func commandSetCommand(encoding: PrinterTextEncoding) throws -> Data {
        guard command.count >= 3 else { throw POSError.commandTooShort }
        let body: Data
        do { body = try encoding.encode(command, unmappable: .fail) } catch {
            throw POSError.unencodable(codePage: encoding.codePage)
        }
        return Self.v + Data([0x00, 0x00, 0x01, 0xAA, 0x22]) + body + Data([0x22])
    }
}

/// Bluetooth Settings dialog (187) (§3.10).
public struct BluetoothSettings: Equatable, Sendable {
    /// BT NAME (`[SET] BtName`).
    public var name = "Printer001"
    /// Name checkbox.
    public var setName = true
    /// BT PINKEY (`[SET] BtPinKey`).
    public var pin = "123456"
    /// PIN checkbox.
    public var setPin = true
    /// BT USER COMMAND.
    public var userCommand = ""
    /// User command checkbox.
    public var sendUserCommand = false

    /// Defaults of the original dialog.
    public init() {}

    /// Set (`ctl 1212`): one write. "AT+NAME" is always present, as in the original.
    public func command(encoding: PrinterTextEncoding) throws -> Data {
        func enc(_ s: String) throws -> Data {
            do { return try encoding.encode(s, unmappable: .fail) } catch {
                throw POSError.unencodable(codePage: encoding.codePage)
            }
        }
        var out = POSCommand.vendor + Data([0x62, 0x74, 0x73, 0x0D, 0x0A]) + Data("AT+NAME".utf8)
        if setName { out += try enc(name) }
        if setPin { out += Data([0x0D, 0x0A]) + Data("AT+PIN".utf8) + (try enc(pin)) }
        if sendUserCommand { out += try enc(userCommand) }
        return out + Data([0x0D, 0x0A, 0x0D, 0x0A, 0x00, 0x00])
    }
}
