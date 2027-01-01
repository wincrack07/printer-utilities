// Draws the sample logos and writes the Traditional receipts bundled with POS Printer Test.
//
//     swift Scripts/make-samples.swift
//
// Run it from the repository root. It writes, in Sources/POSTestCore/Resources/Samples:
// - Logo.bmp: the app's monochrome mark (docs/brand/monochrome.svg), 172 × 172, 1-bit.
// - Pattern.bmp: a print-quality test pattern as wide as a 58 mm head, 384 × 96, 1-bit.
// - Traditional_58.jsp, Traditional_76.jsp, Traditional_80.jsp: a receipt for an invented
//   shop in raw ESC/POS with Big5 text, one per paper width.
// The text samples (Characters.txt, Chinese.txt) are plain UTF-8 and edited by hand.

import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let samples = root.appendingPathComponent("Sources/POSTestCore/Resources/Samples")

// MARK: 1-bit bitmaps

/// A black-and-white image, `true` = black, row 0 at the top.
struct Mono {
    let width: Int, height: Int
    var pixels: [Bool]
    init(_ width: Int, _ height: Int) {
        self.width = width; self.height = height
        pixels = Array(repeating: false, count: width * height)
    }
    subscript(x: Int, y: Int) -> Bool {
        get { pixels[y * width + x] }
        set { if (0..<width).contains(x), (0..<height).contains(y) { pixels[y * width + x] = newValue } }
    }
    mutating func fill(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ ink: (Int, Int) -> Bool = { _, _ in true }) {
        for y in y0..<(y0 + h) { for x in x0..<(x0 + w) { self[x, y] = ink(x - x0, y - y0) } }
    }

    /// A Windows BMP: BITMAPINFOHEADER, 1 bit per pixel, palette black then white, bottom-up rows.
    var bmp: Data {
        let rowBytes = (width + 31) / 32 * 4
        let imageSize = rowBytes * height
        var d = Data()
        func u16(_ v: Int) { d.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
        func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16 & 0xFFFF) }
        d.append(contentsOf: Array("BM".utf8)); u32(62 + imageSize); u32(0); u32(62)
        u32(40); u32(width); u32(height); u16(1); u16(1); u32(0); u32(imageSize)
        u32(3780); u32(3780); u32(0); u32(0)
        d.append(contentsOf: [0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0])
        for y in (0..<height).reversed() {
            var row = [UInt8](repeating: 0, count: rowBytes)
            for x in 0..<width where !self[x, y] { row[x / 8] |= 0x80 >> UInt8(x % 8) }
            d.append(contentsOf: row)
        }
        return d
    }
}

/// The brand mark, centered with an 8-dot margin and thresholded at 50 %.
func logo() -> Mono {
    let size = 172, margin = 8
    let svg = root.appendingPathComponent("docs/brand/monochrome.svg")
    guard let mark = NSImage(contentsOf: svg) else { fatalError("cannot read \(svg.path)") }
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    var rect = NSRect(x: margin, y: margin, width: size - 2 * margin, height: size - 2 * margin)
    mark.size = rect.size
    guard let cg = mark.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { fatalError("cannot draw \(svg.path)") }
    ctx.draw(cg, in: rect)
    let gray = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var image = Mono(size, size)
    // CGContext rows start at the top of the buffer.
    for y in 0..<size { for x in 0..<size { image[x, y] = gray[y * size + x] < 128 } }
    return image
}

/// Border, a ruler every 8 dots, nine 32-dot tiles of fine detail and a nine-step dithered ramp from 12 % to solid.
func pattern() -> Mono {
    var p = Mono(384, 96)
    p.fill(0, 0, 384, 1); p.fill(0, 95, 384, 1); p.fill(0, 0, 1, 96); p.fill(383, 0, 1, 96)
    for x in stride(from: 8, to: 384, by: 8) { p.fill(x, 1, 1, x % 64 == 0 ? 7 : x % 32 == 0 ? 5 : 3) }
    let tiles: [(Int, Int) -> Bool] = [
        { x, y in (x + y) % 2 == 0 },                 // 1-dot checkerboard
        { x, y in (x / 2 + y / 2) % 2 == 0 },         // 2-dot checkerboard
        { x, y in (x / 4 + y / 4) % 2 == 0 },         // 4-dot checkerboard
        { x, _ in x % 2 == 0 },                       // 1-dot vertical lines
        { _, y in y % 2 == 0 },                       // 1-dot horizontal lines
        { x, _ in x % 4 < 2 },                        // 2-dot vertical lines
        { x, y in (x + y) % 6 == 0 || (x - y + 36) % 6 == 0 }, // crossed diagonals
        { x, y in                                     // 3-dot ring
            let d = ((Double(x) - 15.5) * (Double(x) - 15.5) + (Double(y) - 15.5) * (Double(y) - 15.5)).squareRoot()
            return d <= 15.5 && d >= 12.5 },
        { _, _ in true },                             // solid
    ]
    for (i, tile) in tiles.enumerated() { p.fill(12 + i * 40, 14, 32, 32, tile) }
    let bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
    for step in 1...9 {
        let level = (step * 16 + 4) / 9
        p.fill(12 + (step - 1) * 40, 56, 32, 32) { x, y in bayer[(y % 4) * 4 + x % 4] < level }
    }
    return p
}

// MARK: Traditional receipts

let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertWindowsCodepageToEncoding(950)))

func encoded(_ s: String) -> Data {
    guard let d = s.data(using: big5, allowLossyConversion: false) else { fatalError("not Big5: \(s)") }
    return d
}

/// Printed width: one column per ASCII character, two per Big5 character.
func columns(_ s: String) -> Int { s.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) } }

/// `left` and `right` on one line of `width` columns.
func line(_ left: String, _ right: String = "", width: Int) -> String {
    left + String(repeating: " ", count: max(1, width - columns(left) - columns(right))) + right
}

func pad(_ s: String, _ n: Int) -> String { String(repeating: " ", count: n - s.count) + s }

struct Paper { let name: String, mm: String, detail: String, width: Int, trailer: Data }

let papers = [
    Paper(name: "58", mm: "48 mm", detail: "384 dots/line", width: 32, trailer: Data([0x0D, 0x0A, 0x0D, 0x0A])),
    Paper(name: "76", mm: "76 mm", detail: "impact, 33 CPL", width: 33, trailer: Data()),
    Paper(name: "80", mm: "72 mm", detail: "576 dots/line", width: 48, trailer: Data()),
]

func receipt(_ paper: Paper) -> Data {
    let w = paper.width
    let rule = String(repeating: "-", count: w)
    let items = [("鉛筆 Pencil HB", "3", "1.50"), ("筆記本 Notebook A5", "2", "5.80"),
                 ("橡皮擦 Eraser", "1", "0.75"), ("原子筆 Pen, blue", "4", "3.20")]
    var body = [
        "EXAMPLE STATIONERY",
        line("收據 Receipt", "No. 0042", width: w),
        line("2026-01-15 10:30", "POS-\(paper.name)", width: w),
        rule,
        line("品名 Item", "數量    金額", width: w),
    ]
    // Quantity right-aligned under 數量 (4 columns), amount under 金額 (8 columns).
    body += items.map { line($0.0, pad($0.1, 4) + pad($0.2, 8), width: w) }
    body += [
        rule,
        line("合計 Total", "11.25", width: w),
        line("現金 Cash", "20.00", width: w),
        line("找零 Change", "8.75", width: w),
        rule,
        "列印寬度 Print width: \(paper.mm)",
        "規格 \(paper.detail)",
    ]
    var single = Data()
    for high in 0x2...0xF {
        single += Data(String(format: "%Xx ", high).utf8) + Data(UInt8(high * 16)...UInt8(high * 16 + 15)) + Data([0x0A])
    }
    let chinese = ["繁體中文列印測試", "一二三四五六七八九十", "春夏秋冬，東南西北。", "謝謝光臨，歡迎再來！"]

    var d = Data([0x1B, 0x40, 0x0A, 0x0A, 0x0A])                 // ESC @, feeds
    d += Data([0x1C, 0x21, 0x0C, 0x1B, 0x61, 0x01])               // FS ! double size, ESC a center
    d += encoded("範例文具店") + Data([0x0A])
    d += Data([0x1C, 0x21, 0x20, 0x1B, 0x61, 0x20, 0x0A, 0x0A])   // FS ! normal, ESC a left
    d += encoded(body.joined(separator: "\n") + "\n\n")
    d += Data([0x1C, 0x2E])                                       // FS . single-byte characters
    d += Data("Single-byte characters 20-FF\r\n".utf8) + single
    d += Data([0x1C, 0x26])                                       // FS & double-byte characters
    d += encoded(chinese.joined(separator: "\n") + "\n\n")
    d += Data([0x1B, 0x61, 0x01, 0x0A]) + (paper.name == "80" ? Data() : Data([0x0A])) // ESC a center
    d += Data([0x1B, 0x21, 0x20]) + Data("** THANK YOU **".utf8)  // ESC ! double width
    d += Data(repeating: 0x0A, count: 6)
    d += Data([0x1D, 0x56, 0x20, 0x1B, 0x40]) + paper.trailer      // GS V cut, ESC @
    return d
}

// MARK: Write

func write(_ data: Data, _ name: String) throws {
    try data.write(to: samples.appendingPathComponent(name))
    print("\(name)  \(data.count) bytes")
}

try write(logo().bmp, "Logo.bmp")
try write(pattern().bmp, "Pattern.bmp")
for paper in papers { try write(receipt(paper), "Traditional_\(paper.name).jsp") }
