import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Renders QR codes to ``MonoBitmap`` with CoreImage (`CIQRCodeGenerator`),
/// for printers without native QR support (print it with `GS v 0` or `ESC *`).
/// For printers with native QR use ``ESCPOS/qrCode(_:model:moduleSize:errorCorrection:)``.
public enum QRCodeImage {
    /// QR error correction level.
    public enum ErrorCorrection: String, Sendable, CaseIterable {
        /// L, approximately 7% recovery.
        case low = "L"
        /// M, approximately 15% recovery.
        case medium = "M"
        /// Q, approximately 25% recovery.
        case quartile = "Q"
        /// H, approximately 30% recovery.
        case high = "H"
    }

    /// Generates a QR code.
    /// - Parameters:
    ///   - message: bytes to encode (encode text first, e.g. UTF-8 or a code page).
    ///   - errorCorrection: L, M, Q or H.
    ///   - moduleScale: dots per module (1…32).
    ///   - quietZone: white border in modules (the standard asks for 4).
    public static func make(_ message: Data, errorCorrection: ErrorCorrection = .medium,
                            moduleScale: Int = 4, quietZone: Int = 4) throws -> MonoBitmap {
        guard (1...32).contains(moduleScale), (0...16).contains(quietZone), !message.isEmpty else {
            throw ImageError.invalidSize(width: moduleScale, height: quietZone)
        }
        let modules = try moduleMatrix(message, errorCorrection: errorCorrection)
        return modules.padded(left: quietZone, top: quietZone, right: quietZone, bottom: quietZone)
            .scaled(by: moduleScale)
    }

    /// Generates a QR code from UTF-8 text.
    public static func make(_ text: String, errorCorrection: ErrorCorrection = .medium,
                            moduleScale: Int = 4, quietZone: Int = 4) throws -> MonoBitmap {
        try make(Data(text.utf8), errorCorrection: errorCorrection, moduleScale: moduleScale, quietZone: quietZone)
    }

    /// The bare module matrix (one pixel per module, no quiet zone).
    public static func moduleMatrix(_ message: Data, errorCorrection: ErrorCorrection = .medium) throws -> MonoBitmap {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = message
        filter.correctionLevel = errorCorrection.rawValue
        guard let output = filter.outputImage else { throw ImageError.qrGenerationFailed }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0,
              let cg = context.createCGImage(output, from: extent) else { throw ImageError.qrGenerationFailed }
        let gray = try GrayImage(cgImage: cg, conversion: .luminance)
        let full = gray.monochrome(.fixed(128))
        // CoreImage adds its own quiet zone; crop to the dark bounding box.
        var minX = full.width, minY = full.height, maxX = -1, maxY = -1
        for y in 0..<full.height {
            for x in 0..<full.width where full[x, y] {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { throw ImageError.qrGenerationFailed }
        var out = MonoBitmap(width: maxX - minX + 1, height: maxY - minY + 1)
        for y in 0..<out.height {
            for x in 0..<out.width where full[x + minX, y + minY] {
                out[x, y] = true
            }
        }
        return out
    }
}
