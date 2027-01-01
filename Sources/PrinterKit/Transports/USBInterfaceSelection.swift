import Foundation

/// How a USB printer-class interface frames its data (USB Printer Class 1.1, protocol byte).
public enum USBPrinterFraming: Equatable, Sendable {
    /// Protocol 1: bulk OUT only. Writes work; nothing can be read back.
    case unidirectional
    /// Protocol 2: bulk OUT and bulk IN.
    case bidirectional
}

/// One alternate setting of one interface, read from a configuration descriptor.
public struct USBAlternateSetting: Equatable, Sendable {
    /// `bInterfaceNumber`.
    public var interfaceNumber: UInt8
    /// `bAlternateSetting`.
    public var alternateSetting: UInt8
    /// `bInterfaceClass`, `bInterfaceSubClass` and `bInterfaceProtocol`.
    public var interfaceClass: UInt8, interfaceSubclass: UInt8, interfaceProtocol: UInt8
    /// Address of the first bulk OUT endpoint, if any.
    public var bulkOut: UInt8?
    /// Address of the first bulk IN endpoint, if any.
    public var bulkIn: UInt8?

    /// Describe an alternate setting, for example in tests.
    public init(interfaceNumber: UInt8, alternateSetting: UInt8, interfaceClass: UInt8, interfaceSubclass: UInt8,
                interfaceProtocol: UInt8, bulkOut: UInt8? = nil, bulkIn: UInt8? = nil) {
        self.interfaceNumber = interfaceNumber
        self.alternateSetting = alternateSetting
        self.interfaceClass = interfaceClass
        self.interfaceSubclass = interfaceSubclass
        self.interfaceProtocol = interfaceProtocol
        self.bulkOut = bulkOut
        self.bulkIn = bulkIn
    }

    /// The printer framing, or nil when this is not a plain printer interface.
    public var framing: USBPrinterFraming? {
        USBInterfaceSelection.framing(class: interfaceClass, subclass: interfaceSubclass, protocol: interfaceProtocol)
    }
}

/// Which USB interfaces are printers and which alternate setting to use. Pure functions over
/// descriptor values, so they are tested without hardware.
///
/// - Class 7, subclass 1, protocol 2 (bidirectional) is preferred.
/// - Class 7, subclass 1, protocol 1 (unidirectional) is allowed: writes work, and actions
///   that need a reply fail with ``TransportError/writeOnly(_:)``.
/// - Protocol 4 (IPP over USB), protocol 3 (IEEE 1284.4), vendor protocols and other
///   subclasses are not raw ESC/POS pipes and are never listed or opened.
public enum USBInterfaceSelection {
    /// The framing of an interface descriptor, or nil when it is not a plain printer interface.
    public static func framing(class cls: UInt8, subclass: UInt8, protocol proto: UInt8) -> USBPrinterFraming? {
        guard cls == 7, subclass == 1 else { return nil }
        switch proto {
        case 1: return .unidirectional
        case 2: return .bidirectional
        default: return nil
        }
    }

    /// Every alternate setting of every interface in a configuration descriptor, in order.
    /// Parsing stops at the first malformed descriptor.
    public static func alternates(configuration: Data) -> [USBAlternateSetting] {
        let bytes = [UInt8](configuration)
        guard bytes.count >= 4, bytes[1] == 2 else { return [] }
        let total = min(bytes.count, Int(bytes[2]) | Int(bytes[3]) << 8)
        var result: [USBAlternateSetting] = []
        var index = 0
        while index + 2 <= total {
            let length = Int(bytes[index])
            guard length >= 2, index + length <= total else { break }
            switch bytes[index + 1] {
            case 4 where length >= 9:
                result.append(USBAlternateSetting(
                    interfaceNumber: bytes[index + 2], alternateSetting: bytes[index + 3], interfaceClass: bytes[index + 5],
                    interfaceSubclass: bytes[index + 6], interfaceProtocol: bytes[index + 7]))
            case 5 where length >= 7 && !result.isEmpty:
                let address = bytes[index + 2]
                if bytes[index + 3] & 3 == 2 {
                    if address & 0x80 == 0 {
                        if result[result.count - 1].bulkOut == nil { result[result.count - 1].bulkOut = address }
                    } else if result[result.count - 1].bulkIn == nil {
                        result[result.count - 1].bulkIn = address
                    }
                }
            default: break
            }
            index += length
        }
        return result
    }

    /// The alternate setting to select for an interface: bidirectional with both bulk pipes
    /// first, then any printer alternate with a bulk OUT pipe (lowest number first).
    /// Nil when the interface has no usable printer alternate.
    public static func choose(_ alternates: [USBAlternateSetting], interfaceNumber: UInt8) -> USBAlternateSetting? {
        let usable = alternates.filter { $0.interfaceNumber == interfaceNumber && $0.framing != nil && $0.bulkOut != nil }
        if let readable = usable.first(where: { $0.framing == .bidirectional && $0.bulkIn != nil }) { return readable }
        return usable.min { $0.alternateSetting < $1.alternateSetting }
    }
}
