import Foundation
import PrinterKit

/// The two tools of Printer Utilities.
public enum Tool: String, CaseIterable, Sendable {
    /// Gainscha G80 configuration and maintenance.
    case g80
    /// Generic ESC/POS test bench.
    case pos

    /// The gate owner for this tool's work.
    public var owner: GateOwner { self == .g80 ? .g80 : .pos }
}

/// Which tool fits a USB printer, from its descriptors only.
public enum ToolSuggestion {
    /// GigaDevice, maker of the G80's GD32 controller. Its bootloader enumerates as 28E9:028B.
    public static let gigaDeviceVendorID: UInt16 = 0x28E9

    /// G80 when the manufacturer string names Gainscha or the product string contains "G80"
    /// as a separate token (such as "GP-G80" or "G80 Printer"); these are strong matches.
    /// GigaDevice's vendor ID is only a weak match: GigaDevice makes the controller, not the
    /// printer, and no normal-mode G80 VID/PID is known. It suggests G80 only when the device
    /// reports neither a product nor a manufacturer string. Everything else goes to POS
    /// Printer Test.
    public static func tool(vendorID: UInt16, manufacturer: String?, product: String?) -> Tool {
        if let manufacturer, manufacturer.range(of: "gainscha", options: .caseInsensitive) != nil { return .g80 }
        if let product, containsToken("G80", in: product) { return .g80 }
        if vendorID == gigaDeviceVendorID && isBlank(manufacturer) && isBlank(product) { return .g80 }
        return .pos
    }

    private static func isBlank(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
    }

    /// The suggestion for a discovered printer.
    public static func tool(for printer: USBPrinter) -> Tool {
        tool(vendorID: printer.vendorID, manufacturer: printer.manufacturer, product: printer.product)
    }

    private static func containsToken(_ token: String, in text: String) -> Bool {
        let words = text.uppercased().split { !$0.isLetter && !$0.isNumber }
        return words.contains { $0 == Substring(token) }
    }
}

extension USBPrinter {
    /// Product, manufacturer and serial number for the connection bar.
    public var detailName: String {
        let name = product ?? String(format: "%04X:%04X", vendorID, productID)
        var parts = [name]
        if let manufacturer, !manufacturer.isEmpty { parts.append(manufacturer) }
        if let serialNumber, !serialNumber.isEmpty { parts.append("SN " + serialNumber) } else { parts.append(id) }
        return parts.joined(separator: " · ")
    }
}
