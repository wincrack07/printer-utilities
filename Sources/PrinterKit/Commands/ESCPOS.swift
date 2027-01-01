import Foundation

/// Standalone ESC/POS byte sequences. Concatenate with Data.+ before writing.
public enum ESCPOS {
    /// Horizontal position at the start of a line.
    public enum Alignment: UInt8 {
        /// Align at the left margin.
        case left
        /// Center the line.
        case center
        /// Align at the right margin.
        case right
    }
    /// Underline thickness in dots.
    public enum Underline: UInt8 {
        /// Disable underline.
        case off
        /// One-dot rule.
        case single
        /// Two-dot rule.
        case double
    }
    /// Cutter mode, subject to the installed cutter.
    public enum Cut: UInt8 {
        /// Separate the receipt.
        case full
        /// Leave a tear tab.
        case partial
    }
    /// Cash drawer connector pin.
    public enum DrawerPin: UInt8 {
        /// Drive connector pin 2.
        case pin2
        /// Drive connector pin 5.
        case pin5
    }
    /// Real-time query selector.
    public enum Status: UInt8 {
        /// Printer status.
        case printer = 1
        /// Offline cause.
        case offline
        /// Error cause.
        case error
        /// Paper sensor state.
        case paper
    }
    /// GS v 0 and FS p expansion.
    public enum Scale: UInt8, CaseIterable {
        /// One dot per pixel.
        case normal
        /// Expand each column twice.
        case doubleWidth
        /// Expand each row twice.
        case doubleHeight
        /// Double both dimensions.
        case doubleBoth
    }
    /// ESC * vertical dot count and horizontal density.
    public enum BitImageMode: UInt8 {
        /// 8-dot single density.
        case single8
        /// 8-dot double density.
        case double8
        /// 24-dot single density.
        case single24 = 32
        /// 24-dot double density.
        case double24
    }
    /// GS k length-prefixed symbology selectors.
    public enum Barcode: UInt8, CaseIterable {
        /// UPC-A.
        case upcA = 65
        /// UPC-E.
        case upcE
        /// EAN-13.
        case ean13
        /// EAN-8.
        case ean8
        /// Code 39.
        case code39
        /// Interleaved 2 of 5.
        case itf
        /// Codabar with start and stop letters.
        case codabar
        /// Code 93.
        case code93
        /// Code 128 with an explicit initial code set.
        case code128
    }
    /// Human-readable text placement.
    public enum HRI: UInt8 {
        /// Suppress readable text.
        case none
        /// Text above the bars.
        case above
        /// Text below the bars.
        case below
        /// Text above and below the bars.
        case both
    }
    /// Human-readable text typeface.
    public enum HRIFont: UInt8 {
        /// Printer font A.
        case a
        /// Printer font B.
        case b
    }
    /// QR model selector.
    public enum QRModel: UInt8 {
        /// Original QR model.
        case model1 = 49
        /// QR Code Model 2.
        case model2
    }
    /// Two or four little-endian bytes preceding the graphics payload.
    public enum GraphicsFormat {
        /// GS ( L with a 16-bit payload length.
        case gsParenL
        /// GS 8 L with a 32-bit payload length.
        case gs8L
    }

    /// ESC @ resets printer modes.
    public static let initialize = Data([0x1b, 0x40])
    /// Print the current line and advance.
    public static let lineFeed = Data([0x0a])
    /// ESC d prints and feeds by line count.
    public static func feed(lines: UInt8) -> Data { Data([0x1b, 0x64, lines]) }
    /// ESC J prints and feeds by vertical motion units.
    public static func feed(dots: UInt8) -> Data { Data([0x1b, 0x4a, dots]) }
    /// GS V. Pass zero to feed to the cutting position, nil to cut immediately.
    public static func cut(_ mode: Cut, feed: UInt8? = nil) -> Data {
        if let feed { return Data([0x1d, 0x56, 65 + mode.rawValue, feed]) }
        return Data([0x1d, 0x56, mode.rawValue])
    }
    /// ESC p pulse timings in 2 ms units.
    public static func drawerKick(_ pin: DrawerPin, on: UInt8 = 30, off: UInt8 = 255) -> Data {
        Data([0x1b, 0x70, pin.rawValue, on, off])
    }
    /// ESC a alignment.
    public static func align(_ value: Alignment) -> Data { Data([0x1b, 0x61, value.rawValue]) }
    /// ESC E emphasized print.
    public static func bold(_ enabled: Bool) -> Data { Data([0x1b, 0x45, enabled ? 1 : 0]) }
    /// ESC - underline.
    public static func underline(_ value: Underline) -> Data { Data([0x1b, 0x2d, value.rawValue]) }
    /// GS ! character magnification, 1 through 8 per axis.
    public static func size(width: Int, height: Int) throws -> Data {
        guard (1...8).contains(width), (1...8).contains(height) else { throw TransportError.invalidParameter("GS !") }
        return Data([0x1d, 0x21, UInt8((width - 1) << 4 | (height - 1))])
    }
    /// ESC t printer table index, distinct from a Windows code page number.
    public static func codePage(_ index: UInt8) -> Data { Data([0x1b, 0x74, index]) }
    /// DLE EOT requests one status byte.
    public static func realTimeStatus(_ status: Status) -> Data { Data([0x10, 4, status.rawValue]) }

    /// GS k form 2. Supply ASCII data, including the code set prefix for Code 128.
    /// Width is 2…6, height 1…255. Omit font to retain the current font.
    public static func barcode(_ type: Barcode, data: Data, width: Int = 3, height: Int = 128,
                               hri: HRI = .none, font: HRIFont? = nil) throws -> Data {
        let n = data.count
        guard (1...255).contains(n), (2...6).contains(width), (1...255).contains(height) else {
            throw TransportError.invalidParameter("GS k")
        }
        let digits = data.allSatisfy { (48...57).contains($0) }
        let valid: Bool
        switch type {
        case .upcA: valid = digits && (11...12).contains(n)
        case .upcE: valid = digits && [6,7,8,11,12].contains(n)
        case .ean13: valid = digits && (12...13).contains(n)
        case .ean8: valid = digits && (7...8).contains(n)
        case .itf: valid = digits && n.isMultiple(of: 2)
        case .code39: valid = data.allSatisfy { "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./".utf8.contains($0) }
        case .codabar:
            valid = n >= 3 && "ABCDabcd".utf8.contains(data.first!) && "ABCDabcd".utf8.contains(data.last!)
                && data.dropFirst().dropLast().allSatisfy { "0123456789$+-./:".utf8.contains($0) }
        case .code93: valid = data.allSatisfy { $0 < 128 }
        case .code128:
            valid = n >= 3 && data.first == 123 && (65...67).contains(data[data.startIndex + 1])
                && data.allSatisfy { $0 < 128 }
        }
        guard valid else { throw TransportError.invalidParameter("GS k \(type)") }
        var result = Data([0x1d, 0x48, hri.rawValue])
        if let font { result.append(contentsOf: [0x1d, 0x66, font.rawValue]) }
        result.append(contentsOf: [0x1d, 0x77, UInt8(width), 0x1d, 0x68, UInt8(height), 0x1d, 0x6b, type.rawValue, UInt8(n)])
        return result + data
    }

    private static func symbol(_ body: Data) -> Data {
        var header = Data([0x1d, 0x28, 0x6b])
        header.appendUInt16LE(body.count)
        return header + body
    }

    /// GS ( k QR model, module width (1…16), ECC, store and print.
    public static func qrCode(_ message: Data, model: QRModel = .model2, moduleSize: Int = 4,
                              errorCorrection: QRCodeImage.ErrorCorrection = .medium) throws -> Data {
        guard (1...16).contains(moduleSize), (1...7089).contains(message.count) else {
            throw TransportError.invalidParameter("QR")
        }
        let ecc: UInt8
        switch errorCorrection {
        case .low: ecc = 48
        case .medium: ecc = 49
        case .quartile: ecc = 50
        case .high: ecc = 51
        }
        var result = symbol(Data([49, 65, model.rawValue, 0]))
        result += symbol(Data([49, 67, UInt8(moduleSize)]))
        result += symbol(Data([49, 69, ecc]))
        result += symbol(Data([49, 80, 48]) + message)
        return result + symbol(Data([49, 81, 48]))
    }

    /// GS ( k PDF417. Columns 0…30, rows 0 or 3…90 (zero = auto),
    /// module width 2…8, row height multiplier 2…8, ECC level 0…8.
    public static func pdf417(_ message: Data, columns: Int = 0, rows: Int = 0,
                              width: Int = 3, height: Int = 3, level: Int = 2, compact: Bool = false) throws -> Data {
        guard (0...30).contains(columns), rows == 0 || (3...90).contains(rows),
              (2...8).contains(width), (2...8).contains(height), (0...8).contains(level),
              (1...2710).contains(message.count) else { throw TransportError.invalidParameter("PDF417") }
        var result = Data()
        for (i, n) in [columns, rows, width, height].enumerated() {
            result += symbol(Data([48, UInt8(65 + i), UInt8(n)]))
        }
        result += symbol(Data([48, 69, 48, UInt8(48 + level)]))
        result += symbol(Data([48, 70, compact ? 1 : 0]))
        result += symbol(Data([48, 80, 48]) + message)
        return result + symbol(Data([48, 81, 48]))
    }

    private static func dimensions(_ x: Int, _ y: Int) throws -> Data {
        guard (1...65535).contains(x), (1...65535).contains(y) else { throw ImageError.invalidSize(width: x, height: y) }
        var result = Data()
        result.appendUInt16LE(x)
        result.appendUInt16LE(y)
        return result
    }

    /// GS v 0, width in bytes, height in dots.
    public static func raster(_ image: MonoBitmap, scale: Scale = .normal) throws -> Data {
        try Data([0x1d, 0x76, 0x30, scale.rawValue]) + dimensions(image.bytesPerRow, image.height) + image.rasterData()
    }

    /// ESC * bands with ESC 3 line spacing, LF per band and ESC 2 restore.
    public static func bitImage(_ image: MonoBitmap, mode: BitImageMode = .double24) throws -> Data {
        let dots = mode.rawValue >= 32 ? 24 : 8
        guard (1...65535).contains(image.width), image.height > 0 else {
            throw ImageError.invalidSize(width: image.width, height: image.height)
        }
        var result = Data([0x1b, 0x33, UInt8(dots)])
        for top in stride(from: 0, to: image.height, by: dots) {
            result.append(contentsOf: [0x1b, 0x2a, mode.rawValue])
            result.appendUInt16LE(image.width)
            result += image.columnData(bandTop: top, dotsPerColumn: dots)
            result += lineFeed
        }
        return result + Data([0x1b, 0x32])
    }

    /// FS q replaces all NV bit images. Use .bottom for the G80 utility.
    public static func defineNV(_ images: [MonoBitmap], alignment: MonoBitmap.PartialBlockAlignment = .top) throws -> Data {
        guard (1...255).contains(images.count) else { throw TransportError.invalidParameter("FS q") }
        var result = Data([0x1c, 0x71, UInt8(images.count)])
        for image in images {
            result += try dimensions(image.bytesPerRow, (image.height + 7) / 8)
            result += image.nvBitImageData(partialBlockAlignment: alignment).data
        }
        return result
    }

    /// FS p prints a 1-based logo (1…255).
    public static func printNV(_ number: Int, scale: Scale = .normal) throws -> Data {
        guard (1...255).contains(number) else { throw TransportError.invalidParameter("FS p") }
        return Data([0x1c, 0x70, UInt8(number), scale.rawValue])
    }

    private static func graphic(_ body: Data, format: GraphicsFormat) throws -> Data {
        var result = Data([0x1d, format == .gs8L ? 0x38 : 0x28, 0x4c])
        if format == .gs8L {
            result.appendUInt32LE(UInt32(body.count))
        } else {
            guard body.count <= 65535 else { throw TransportError.invalidParameter("GS ( L") }
            result.appendUInt16LE(body.count)
        }
        return result + body
    }

    private static func keyBytes(_ key: (UInt8, UInt8)) throws -> Data {
        guard (32...126).contains(key.0), (32...126).contains(key.1) else { throw TransportError.invalidParameter("kc1/kc2") }
        return Data([key.0, key.1])
    }

    /// NV graphics function 67. Uses standard k+11 length and byte-padded dot width.
    public static func storeGraphic(_ image: MonoBitmap, key: (UInt8, UInt8),
                                    format: GraphicsFormat = .gs8L) throws -> Data {
        var body = try Data([48, 67, 48]) + keyBytes(key) + Data([1])
        body += try dimensions(image.bytesPerRow * 8, image.height)
        body.append(49)
        body += image.rasterData()
        return try graphic(body, format: format)
    }

    /// NV graphics function 69, normal or double per axis.
    public static func printGraphic(key: (UInt8, UInt8), scale: Scale = .normal,
                                    format: GraphicsFormat = .gsParenL) throws -> Data {
        let factors = Data([1 + (scale.rawValue & 1), 1 + (scale.rawValue >> 1)])
        return try graphic(Data([48, 69]) + keyBytes(key) + factors, format: format)
    }
}
