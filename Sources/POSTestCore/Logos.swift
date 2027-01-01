import Foundation
import PrinterKit

/// One write to the printer, optionally followed by a pause (the original's `Sleep`).
public struct POSStep: Equatable, Sendable {
    /// Bytes of one original send call.
    public var data: Data
    /// Pause after the write.
    public var pause: Duration
    /// The next step completes the command this one starts (one protocol frame): once this
    /// step is written, the link writes the next one too, without stopping between them.
    public var continues: Bool
    /// This step starts or is a protocol frame the printer must receive whole, such as an NV
    /// definition or erasure: once its first byte is written, it and the steps it continues
    /// are sent to the end, with their pauses, even if the caller is cancelled. Implied by
    /// ``continues``.
    public var frame: Bool

    /// A write and its trailing pause.
    public init(_ data: Data, pause: Duration = .zero, continues: Bool = false, frame: Bool = false) {
        self.data = data
        self.pause = pause
        self.continues = continues
        self.frame = frame || continues
    }

    /// An NV definition or erasure written as one frame.
    public static func nv(_ data: Data, pause: Duration = .zero) -> POSStep {
        POSStep(data, pause: pause, frame: true)
    }
}

extension Array where Element == Data {
    /// One step per send, without pauses.
    public var steps: [POSStep] { map { POSStep($0) } }
}

/// A bitmap opened in a logo dialog, converted with the original COLORREF threshold.
public struct POSBitmap: Equatable, Sendable {
    /// Source file.
    public let url: URL?
    /// 1-bit pixels, `true` = black.
    public let bitmap: MonoBitmap

    /// Wrap an existing bitmap (tests and previews).
    public init(bitmap: MonoBitmap, url: URL? = nil) {
        self.bitmap = bitmap
        self.url = url
    }

    /// Load a BMP (or any ImageIO format). A pixel is black when its COLORREF
    /// `0x00BBGGRR` is below 8,000,000, as in the original.
    public static func load(contentsOf url: URL) throws -> POSBitmap {
        do {
            let mono = try MonoBitmap.load(contentsOf: url, conversion: .posPrinterTest, threshold: .fixed(128))
            return POSBitmap(bitmap: mono, url: url)
        } catch {
            throw POSError.bitmapLoadFailed
        }
    }

    /// Pixel width.
    public var width: Int { bitmap.width }
    /// Pixel height.
    public var height: Int { bitmap.height }
    /// Size reported by the original status line: `ceil8(h) / 8 × w` bytes.
    public var reportedSize: Int { (height + 7) / 8 * width }
}

/// Print size of NV logos: the FS p mode `m` or the GS ( L scale (x, y).
public enum LogoScale: Int, CaseIterable, Sendable {
    /// Original size.
    case normal = 0
    /// Double width.
    case doubleWidth = 1
    /// Double height.
    case doubleHeight = 2
    /// Double width and height.
    case doubleBoth = 3

    /// GS ( L horizontal and vertical scale.
    public var factors: (x: UInt8, y: UInt8) {
        switch self {
        case .normal: return (1, 1)
        case .doubleWidth: return (2, 1)
        case .doubleHeight: return (1, 2)
        case .doubleBoth: return (2, 2)
        }
    }
}

/// NV logo and raster commands of dialogs 141, 197, 203 and 205.
public enum POSLogo {
    static let printPreamble = Data([0x1B, 0x40, 0x1B, 0x61, 0x01, 0x1D, 0x54])
    /// Six line feeds and a NUL sent after every NV logo print.
    public static let printFeed = Data([0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x00])
    /// Cut appended by "cut after print": `1D 56 01 00 0A 0A 00`.
    public static let printCut = Data([0x1D, 0x56, 0x01, 0x00, 0x0A, 0x0A, 0x00])

    static func ensureNonEmpty(_ image: MonoBitmap) throws {
        guard image.width > 0, image.height > 0 else { throw POSError.noBitmap }
    }

    static func sizeAndColumns(_ image: MonoBitmap) throws -> Data {
        let nv = image.nvBitImageData(partialBlockAlignment: .top)
        guard nv.xBytes <= 0xFFFF, nv.yBytes <= 0xFFFF else { throw POSError.bitmapTooLarge }
        var out = Data()
        out.appendUInt16LE(nv.xBytes)
        out.appendUInt16LE(nv.yBytes)
        return out + nv.data
    }

    // MARK: FS q / FS p (dialog 141)

    /// Download (`ctl 1015`): `1C 71 01 xL xH yL yH` + column-major data + `00 00 00`,
    /// then the original's 200 ms and 700 ms pauses.
    public static func fsqDownload(_ image: MonoBitmap) throws -> [POSStep] {
        try ensureNonEmpty(image)
        let data = Data([0x1C, 0x71, 0x01]) + (try sizeAndColumns(image)) + Data([0x00, 0x00, 0x00])
        return [.nv(data, pause: .milliseconds(900))]
    }

    /// Print (`ctl 1016`): FS p logo 1 in mode `m`, six feeds and the optional cut.
    public static func fspPrint(scale: LogoScale, cut: Bool) -> [Data] {
        var sends = [printPreamble + Data([0x1C, 0x70, 0x01, 0x30 + UInt8(scale.rawValue), 0x1B, 0x40, 0x00]), printFeed]
        if cut { sends.append(printCut) }
        return sends
    }

    /// Clear (`ctl 1017`): stores a blank 8 × 8 logo over NV logo 1.
    public static let fsqClear = Data([0x1C, 0x71, 0x01, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
                                       0x00, 0x00, 0x00, 0x00, 0x00])

    /// Multi-logo download (dialog 203): `1C 71 n`, then each image's size and
    /// column data without trailer, each followed by a 200 ms pause.
    public static func fsqMultiDownload(_ images: [MonoBitmap]) throws -> [POSStep] {
        guard !images.isEmpty else { throw POSError.noPictures }
        guard images.count <= 255 else { throw POSError.outOfRange(field: "Logos", value: images.count, range: 1...255) }
        // One frame: after `1C 71 n` the printer waits for n images, so every step but the
        // last continues the command.
        var steps = [POSStep(Data([0x1C, 0x71, UInt8(images.count)]), continues: true)]
        for (index, image) in images.enumerated() {
            try ensureNonEmpty(image)
            steps.append(POSStep(try sizeAndColumns(image), pause: .milliseconds(200), continues: index < images.count - 1,
                                 frame: true))
        }
        return steps
    }

    // MARK: GS 8 L / GS ( L (dialog 197)

    /// Validate kc1 (32…126). kc2 is not validated, as in the original.
    public static func validateKeyCode(_ kc1: Int) throws {
        guard (32...126).contains(kc1) else { throw POSError.invalidKeyCode }
    }

    /// Download (`ctl 1015`): `1D 38 4C p1 p2 p3 p4 30 43 30 kc1 kc2 01 xL xH yL yH 31 data`.
    ///
    /// The original declares `p = k + 9`, two less than the ESC/POS definition `k + 11`.
    /// Pass `standardLength: true` to send `k + 11`.
    public static func gs8LDownload(_ image: MonoBitmap, kc1: Int, kc2: UInt8, standardLength: Bool = false) throws -> Data {
        try validateKeyCode(kc1)
        try ensureNonEmpty(image)
        let widthDots = image.bytesPerRow * 8
        guard widthDots <= 0xFFFF, image.height <= 0xFFFF else { throw POSError.bitmapTooLarge }
        let raster = image.rasterData()
        var out = Data([0x1D, 0x38, 0x4C])
        out.appendUInt32LE(UInt32(raster.count + (standardLength ? 11 : 9)))
        out += Data([0x30, 0x43, 0x30, UInt8(kc1), kc2, 0x01])
        out.appendUInt16LE(widthDots)
        out.appendUInt16LE(image.height)
        out.append(0x31)
        return out + raster
    }

    /// Print (`ctl 1016`): GS ( L function 69 with the scale, six feeds and the optional cut.
    public static func gsLPrint(kc1: Int, kc2: UInt8, scale: LogoScale, cut: Bool) throws -> [Data] {
        try validateKeyCode(kc1)
        let f = scale.factors
        var sends = [printPreamble + Data([0x1D, 0x28, 0x4C, 0x06, 0x00, 0x30, 0x45, UInt8(kc1), kc2, f.x, f.y]), printFeed]
        if cut { sends.append(printCut) }
        return sends
    }

    /// Clear one (`ctl 1017`): `1D 28 4C 04 00 30 42 kc1 kc2`.
    public static func gsLClear(kc1: Int, kc2: UInt8) throws -> Data {
        try validateKeyCode(kc1)
        return Data([0x1D, 0x28, 0x4C, 0x04, 0x00, 0x30, 0x42, UInt8(kc1), kc2])
    }

    /// Clear all (`ctl 1227`): `1D 28 4C 05 00 30 41 43 4C 52`.
    public static let gsLClearAll = Data([0x1D, 0x28, 0x4C, 0x05, 0x00, 0x30, 0x41, 0x43, 0x4C, 0x52])

    // MARK: GS v 0 (dialog 205)

    /// Print (`ctl 1261`): `1D 76 30 00 xL xH yL yH` + row-major data of the whole bitmap.
    /// The selected print width only sets the minimum image width.
    public static func rasterPrint(_ image: MonoBitmap, minimumWidth: Int) throws -> Data {
        try ensureNonEmpty(image)
        guard image.width >= minimumWidth else {
            throw POSError.bitmapNarrowerThanPrintWidth(width: image.width, required: minimumWidth)
        }
        guard image.bytesPerRow <= 0xFFFF, image.height <= 0xFFFF else { throw POSError.bitmapTooLarge }
        var out = Data([0x1D, 0x76, 0x30, 0x00])
        out.appendUInt16LE(image.bytesPerRow)
        out.appendUInt16LE(image.height)
        return out + image.rasterData()
    }
}
