import Foundation
import CoreGraphics
import ImageIO

/// Errors from image loading and conversion.
public enum ImageError: Error, Equatable, Sendable, LocalizedError {
    /// The file or data is not an image ImageIO can decode.
    case cannotDecode
    /// The requested size is zero or too large.
    case invalidSize(width: Int, height: Int)
    /// QR generation failed (message too long for the chosen correction level).
    case qrGenerationFailed

    /// Localized English or Spanish message suitable for a dialog.
    public var errorDescription: String? {
        switch self {
        case .cannotDecode: return PKStrings.text("image.cannotDecode", "The image could not be opened.")
        case .invalidSize: return PKStrings.text("image.invalidSize", "The image size is not valid.")
        case .qrGenerationFailed: return PKStrings.text("image.qrFailed", "The QR code could not be generated.")
        }
    }
}

/// An 8-bit grayscale image (0 = black, 255 = white), the intermediate step
/// between a decoded picture and a 1-bit ``MonoBitmap``.
public struct GrayImage: Equatable, Sendable {
    /// Horizontal pixel count.
    public let width: Int
    /// Vertical pixel count.
    public let height: Int
    /// Row-major pixels, `width * height` values.
    public var pixels: [UInt8]

    /// How color pixels become gray.
    public enum Conversion: Sendable, Hashable {
        /// ITU-R BT.601 luma: 0.299 R + 0.587 G + 0.114 B, rounded.
        case luminance
        /// Truncated (R + G + B) / 3, as G80 Utility's `ToGray(bitmap, 1)`.
        case average
        /// POS Printer Test COLORREF threshold, returned as binary gray.
        case posPrinterTest
    }

    /// How a gray image becomes 1-bit.
    public enum Threshold: Sendable, Hashable {
        /// Black when gray < value.
        case fixed(UInt8)
        /// G80 Utility's iterative mean threshold (see ``GrayImage/g80Threshold()``),
        /// including its shortcut for images that are already pure black and white.
        case iterativeG80
        /// Floyd–Steinberg error diffusion around the given level.
        case floydSteinberg(UInt8)
    }

    /// Creates an image from raw pixels. `pixels.count` must be `width * height`.
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width >= 0 && height >= 0 && pixels.count == width * height, "pixel count mismatch")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Gray value at (x, y).
    public subscript(x: Int, y: Int) -> UInt8 {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    // MARK: Loading

    /// Decodes BMP, PNG, JPEG, GIF, TIFF… from a file. Transparent pixels are
    /// composited on white.
    public static func load(contentsOf url: URL, conversion: Conversion = .luminance, frame: Int = 0) throws -> GrayImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ImageError.cannotDecode }
        return try load(source: src, conversion: conversion, frame: frame)
    }

    /// Decodes an image from memory.
    public static func load(data: Data, conversion: Conversion = .luminance, frame: Int = 0) throws -> GrayImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImageError.cannotDecode }
        return try load(source: src, conversion: conversion, frame: frame)
    }

    private static func load(source: CGImageSource, conversion: Conversion, frame: Int) throws -> GrayImage {
        guard frame >= 0, frame < CGImageSourceGetCount(source),
              let cg = CGImageSourceCreateImageAtIndex(source, frame, nil) else { throw ImageError.cannotDecode }
        return try GrayImage(cgImage: cg, conversion: conversion)
    }

    /// Converts a `CGImage`, compositing transparency on white.
    public init(cgImage: CGImage, conversion: Conversion = .luminance) throws {
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0, w <= 65_535, h <= 65_535 else { throw ImageError.invalidSize(width: w, height: h) }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw ImageError.cannotDecode }
        var gray = [UInt8](repeating: 255, count: w * h)
        for i in 0..<(w * h) {
            let r = Int(rgba[i * 4]), g = Int(rgba[i * 4 + 1]), b = Int(rgba[i * 4 + 2])
            switch conversion {
            case .posPrinterTest:
                gray[i] = (b << 16 | g << 8 | r) < 8_000_000 ? 0 : 255
            case .average:
                gray[i] = UInt8((r + g + b) / 3)
            case .luminance:
                gray[i] = UInt8(min(255, (299 * r + 587 * g + 114 * b + 500) / 1000))
            }
        }
        self.init(width: w, height: h, pixels: gray)
    }

    /// The image as a grayscale `CGImage` (for previews).
    public func makeCGImage() -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: Scaling

    /// Resamples to exactly `width × height` with high-quality interpolation.
    public func resized(width newWidth: Int, height newHeight: Int) throws -> GrayImage {
        guard newWidth > 0, newHeight > 0, newWidth <= 65_535, newHeight <= 65_535 else {
            throw ImageError.invalidSize(width: newWidth, height: newHeight)
        }
        if newWidth == width && newHeight == height { return self }
        guard let src = makeCGImage() else { throw ImageError.invalidSize(width: width, height: height) }
        var out = [UInt8](repeating: 255, count: newWidth * newHeight)
        let ok: Bool = out.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: newWidth, height: newHeight, bitsPerComponent: 8,
                                      bytesPerRow: newWidth, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(src, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
            return true
        }
        guard ok else { throw ImageError.invalidSize(width: newWidth, height: newHeight) }
        return GrayImage(width: newWidth, height: newHeight, pixels: out)
    }

    /// Resamples to `width`, keeping the aspect ratio.
    public func resized(toWidth newWidth: Int) throws -> GrayImage {
        guard width > 0 else { throw ImageError.invalidSize(width: width, height: height) }
        let h = max(1, Int((Double(height) * Double(newWidth) / Double(width)).rounded()))
        return try resized(width: newWidth, height: h)
    }

    /// Shrinks to fit `maxWidth` (keeping aspect); returns `self` if it already fits.
    public func fitting(maxWidth: Int) throws -> GrayImage {
        width <= maxWidth ? self : try resized(toWidth: maxWidth)
    }

    // MARK: 1-bit conversion

    /// True when every pixel is 0 or 255.
    public var isBlackAndWhite: Bool {
        pixels.allSatisfy { $0 == 0 || $0 == 255 }
    }

    /// Converts to 1-bit.
    public func monochrome(_ threshold: Threshold = .fixed(128)) -> MonoBitmap {
        switch threshold {
        case .fixed(let t):
            return MonoBitmap(width: width, height: height, pixels: pixels.map { $0 < t })
        case .iterativeG80:
            if isBlackAndWhite {
                return MonoBitmap(width: width, height: height, pixels: pixels.map { $0 == 0 })
            }
            let t = g80Threshold()
            return MonoBitmap(width: width, height: height, pixels: pixels.map { Int($0) <= t })
        case .floydSteinberg(let t):
            return dithered(level: t)
        }
    }

    /// G80 Utility's `Thresholding`: iterative means of the classes below and
    /// above the current threshold (fallbacks 20 and 180), at most 100 rounds.
    /// Pixels with gray > result are white, the rest black.
    public func g80Threshold() -> Int {
        var hist = [Int](repeating: 0, count: 256)
        for p in pixels { hist[Int(p)] += 1 }
        guard let lo = hist.firstIndex(where: { $0 > 0 }), let hi = hist.lastIndex(where: { $0 > 0 }) else { return 127 }
        func mean(_ range: Range<Int>, _ fallback: Int) -> Int {
            var weighted = 0, count = 0
            for g in range where g >= 0 && g < 256 {
                weighted += g * hist[g]
                count += hist[g]
            }
            if weighted == 0 { return fallback }
            return weighted / count
        }
        var old = -1
        var next = (lo + hi) / 2
        var rounds = 0
        while rounds < 100 && old != next {
            old = next
            let a = mean(lo..<max(lo, old), 20)
            let b = mean((old + 1)..<max(old + 1, hi), 180)
            next = (a + b) / 2
            rounds += 1
        }
        return old
    }

    private func dithered(level: UInt8) -> MonoBitmap {
        var err = pixels.map { Int($0) * 16 }
        var out = [Bool](repeating: false, count: width * height)
        let t = Int(level) * 16
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let old = err[i]
                let black = old < t
                out[i] = black
                let e = old - (black ? 0 : 255 * 16)
                if x + 1 < width { err[i + 1] += e * 7 / 16 }
                if y + 1 < height {
                    if x > 0 { err[i + width - 1] += e * 3 / 16 }
                    err[i + width] += e * 5 / 16
                    if x + 1 < width { err[i + width + 1] += e * 1 / 16 }
                }
            }
        }
        return MonoBitmap(width: width, height: height, pixels: out)
    }
}
