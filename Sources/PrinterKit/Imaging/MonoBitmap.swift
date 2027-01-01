import Foundation
import CoreGraphics

/// A 1-bit image ready for printer commands. `true` pixels are black (printed).
public struct MonoBitmap: Equatable, Sendable {
    /// Horizontal pixel count.
    public let width: Int
    /// Vertical pixel count.
    public let height: Int
    /// Row-major pixels, `width * height` values, `true` = black.
    public private(set) var pixels: [Bool]

    /// Creates a bitmap from raw pixels. `pixels.count` must be `width * height`.
    public init(width: Int, height: Int, pixels: [Bool]) {
        precondition(width >= 0 && height >= 0 && pixels.count == width * height, "pixel count mismatch")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// An all-white bitmap.
    public init(width: Int, height: Int) {
        self.init(width: width, height: height, pixels: [Bool](repeating: false, count: max(0, width * height)))
    }

    /// Builds a bitmap from text rows, handy for fixtures: `#`, `X`, `1` or `*`
    /// are black, anything else white. All rows must have the same length.
    public init(rows: [String]) {
        let w = rows.first?.count ?? 0
        precondition(rows.allSatisfy { $0.count == w }, "rows must have equal length")
        self.init(width: w, height: rows.count,
                  pixels: rows.flatMap { $0.map { "#X1*".contains($0) } })
    }

    /// Pixel at (x, y); out-of-range reads are white.
    public subscript(x: Int, y: Int) -> Bool {
        get {
            guard x >= 0, y >= 0, x < width, y < height else { return false }
            return pixels[y * width + x]
        }
        set {
            precondition(x >= 0 && y >= 0 && x < width && y < height, "pixel out of range")
            pixels[y * width + x] = newValue
        }
    }

    /// Bytes per raster row: `ceil(width / 8)`.
    public var bytesPerRow: Int { (width + 7) / 8 }

    // MARK: Loading

    /// Loads an image file (BMP, PNG, JPEG, GIF, TIFF) and converts it.
    /// - Parameters:
    ///   - maxWidth: shrink (keeping aspect) when wider, e.g. 384 or 576 dots.
    ///   - width: resample to exactly this width (keeping aspect); wins over `maxWidth`.
    public static func load(contentsOf url: URL, maxWidth: Int? = nil, width: Int? = nil,
                            conversion: GrayImage.Conversion = .luminance,
                            threshold: GrayImage.Threshold = .fixed(128)) throws -> MonoBitmap {
        var gray = try GrayImage.load(contentsOf: url, conversion: conversion)
        if let width { gray = try gray.resized(toWidth: width) } else if let maxWidth { gray = try gray.fitting(maxWidth: maxWidth) }
        return gray.monochrome(threshold)
    }

    // MARK: Packing

    /// Raster rows, MSB first, each row padded with white bits to whole bytes.
    /// Layout of `GS v 0` and `GS ( L` raster data.
    public func rasterData() -> Data {
        let bpr = bytesPerRow
        var out = Data(count: bpr * height)
        out.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                let row = y * width
                for x in 0..<width where pixels[row + x] {
                    buf[y * bpr + x / 8] |= UInt8(0x80 >> (x % 8))
                }
            }
        }
        return out
    }

    /// Column data for one `ESC *` band: for each column left to right,
    /// `dotsPerColumn / 8` bytes, top dot in the MSB. Rows past the bottom are white.
    /// - Parameters:
    ///   - bandTop: first row of the band.
    ///   - dotsPerColumn: 8 or 24.
    public func columnData(bandTop: Int, dotsPerColumn: Int) -> Data {
        precondition(dotsPerColumn == 8 || dotsPerColumn == 24, "dotsPerColumn must be 8 or 24")
        let bytesPerColumn = dotsPerColumn / 8
        var out = Data(count: width * bytesPerColumn)
        for x in 0..<width {
            for k in 0..<bytesPerColumn {
                var b: UInt8 = 0
                for bit in 0..<8 where self[x, bandTop + k * 8 + bit] {
                    b |= UInt8(0x80 >> bit)
                }
                out[x * bytesPerColumn + k] = b
            }
        }
        return out
    }

    /// Where the rows of a partial 8-row block go inside its byte in `FS q` data.
    public enum PartialBlockAlignment: Sendable, Hashable {
        /// ESC/POS standard: the block's first row is always bit 7; missing
        /// rows at the bottom are white (zero) low bits.
        case top
        /// G80 Utility compatibility: existing rows of a partial bottom block are
        /// shifted into the low bits (a 3-row block black/white/black → `05`).
        case bottom
    }

    /// `FS q` (NV bit image) data: `ceil(width/8) * 8` columns left to right,
    /// each `ceil(height/8)` vertical bytes top to bottom, MSB = top dot.
    /// Whole missing columns at the right are zero.
    /// - Returns: the x and y sizes in units of 8 dots and the data,
    ///   whose size is `xBytes * yBytes * 8`.
    public func nvBitImageData(partialBlockAlignment: PartialBlockAlignment = .top) -> (xBytes: Int, yBytes: Int, data: Data) {
        let xb = (width + 7) / 8
        let yb = (height + 7) / 8
        var out = Data(count: xb * 8 * yb)
        var i = 0
        for x in 0..<(xb * 8) {
            for block in 0..<yb {
                let top = block * 8
                let rows = min(8, height - top)
                var b: UInt8 = 0
                for r in 0..<rows {
                    b = b << 1 | (self[x, top + r] ? 1 : 0)
                }
                if partialBlockAlignment == .top { b <<= UInt8(8 - rows) }
                out[i] = b
                i += 1
            }
        }
        return (xb, yb, out)
    }

    // MARK: Transformations

    /// The bitmap with black and white swapped.
    public func inverted() -> MonoBitmap {
        MonoBitmap(width: width, height: height, pixels: pixels.map { !$0 })
    }

    /// Each pixel repeated `factor × factor` times.
    public func scaled(by factor: Int) -> MonoBitmap {
        precondition(factor >= 1, "factor must be at least 1")
        if factor == 1 { return self }
        var out = MonoBitmap(width: width * factor, height: height * factor)
        for y in 0..<out.height {
            for x in 0..<out.width where self[x / factor, y / factor] {
                out.pixels[y * out.width + x] = true
            }
        }
        return out
    }

    /// The bitmap placed on a white canvas with `left`/`top`/… margins.
    public func padded(left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0) -> MonoBitmap {
        var out = MonoBitmap(width: width + left + right, height: height + top + bottom)
        for y in 0..<height {
            for x in 0..<width where self[x, y] {
                out.pixels[(y + top) * out.width + x + left] = true
            }
        }
        return out
    }

    /// Rows `range` of the bitmap (clamped).
    public func rows(_ range: Range<Int>) -> MonoBitmap {
        let lo = max(0, range.lowerBound), hi = min(height, range.upperBound)
        guard hi > lo else { return MonoBitmap(width: width, height: 0) }
        return MonoBitmap(width: width, height: hi - lo, pixels: Array(pixels[(lo * width)..<(hi * width)]))
    }

    /// A black-on-white `CGImage` for previews.
    public func makeCGImage() -> CGImage? {
        GrayImage(width: width, height: height, pixels: pixels.map { $0 ? 0 : 255 }).makeCGImage()
    }
}
