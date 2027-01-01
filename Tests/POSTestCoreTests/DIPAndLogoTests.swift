import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import PrinterKit
@testable import POSTestCore

/// DIP bit maps (rows 125–127) and logo conversion (rows 97–118).
final class DIPAndLogoTests: XCTestCase {
    func testP58BitMap() {
        let model = DIPModel.p58
        XCTAssertEqual(model.groups.count, 5)
        XCTAssertEqual(model.encode([1, 0, 0, 0, 0]), 0x01)
        XCTAssertEqual(model.encode([0, 1, 0, 0, 0]), 0x04)
        XCTAssertEqual(model.encode([0, 0, 1, 0, 0]), 0x20)
        XCTAssertEqual(model.encode([0, 0, 0, 1, 0]), 0x40)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 1]), 0x80)
        XCTAssertEqual(model.encode([1, 1, 1, 1, 1]), 0xE5)
        XCTAssertEqual(model.decode(0xFF), [1, 1, 1, 1, 1])
        XCTAssertEqual(model.command(0xFF).hexString, "1F 1B 1F BF E5 00")
    }

    func testP80BitMap() {
        let model = DIPModel.p80
        // All first radios: cutter YES → 0, beeper NO → 0, density Set → 0, Chinese YES → 0, 48/64 → 0, drawer NO → 0, 9600 → 01.
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 0, 0]), 0x40)
        XCTAssertEqual(model.encode([1, 0, 0, 0, 0, 0, 1]), 0x01)
        XCTAssertEqual(model.encode([0, 1, 0, 0, 0, 0, 1]), 0x02)
        XCTAssertEqual(model.encode([0, 0, 1, 0, 0, 0, 1]), 0x04)
        XCTAssertEqual(model.encode([0, 0, 0, 1, 0, 0, 1]), 0x08)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 1, 0, 1]), 0x10)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 1, 1]), 0x20)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 0, 2]), 0xC0)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 0, 3]), 0x80)
        // P80SW=30: 0x1E = beeper YES, density default, Chinese NO, 42/56, 19200.
        XCTAssertEqual(model.decode(30), [0, 1, 1, 1, 1, 0, 1])
        for byte in 0...255 { XCTAssertEqual(model.encode(model.decode(UInt8(byte))), UInt8(byte)) }
    }

    func testP76EBitMap() {
        let model = DIPModel.p76e
        let groups = model.groups
        XCTAssertEqual(groups.count, 7)
        // Double-byte is inverted: ON (first radio) → 0.
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 0, 1]), 0x00)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 1, 0, 1]), 0x10)
        XCTAssertEqual(model.encode([1, 1, 1, 1, 0, 0, 1]), 0x0F)
        // 58 mm paper and characters per line.
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 1, 1]), 0x40)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 1, 0]), 0xC0)
        XCTAssertEqual(model.encode([0, 0, 0, 0, 0, 0, 0]), 0x80)
        XCTAssertEqual(groups[6].labels(in: 0x00), ["40/33CPL", "42/35CPL"])
        XCTAssertEqual(groups[6].labels(in: 0x40), ["30/25CPL", "33/27CPL"])
        // Bit 5 is always written as 0.
        XCTAssertEqual(model.command(0xFF).hexString, "1F 1B 1F BF DF 00")
        for byte in 0...255 where byte & 0x20 == 0 {
            XCTAssertEqual(model.encode(model.decode(UInt8(byte))), UInt8(byte))
        }
    }

    func testDIPIniValues() {
        XCTAssertEqual(DIPModel.iniValue(30), "30")
        XCTAssertEqual(DIPModel.iniValue(0xC0), "-64")
        XCTAssertEqual(DIPModel.byte(fromINI: "-64"), 0xC0)
        XCTAssertEqual(DIPModel.byte(fromINI: "192"), 0xC0)
        XCTAssertEqual(DIPModel.byte(fromINI: nil), 0)
        XCTAssertEqual(DIPModel.allCases.map(\.iniKey), ["P76ESW", "P58SW", "P80SW"])
    }

    /// Rows 125–127: each dialog reads and writes its own key.
    func testDIPSwitchStorage() throws {
        var settings = POSSettings()
        settings.setDIPSwitch(0xC0, for: .p76e)
        settings.setDIPSwitch(0x1E, for: .p58)
        settings.setDIPSwitch(0x05, for: .p80)
        let reloaded = POSSettings(data: try settings.fileData())
        XCTAssertEqual(DIPModel.allCases.map { reloaded.dipSwitch(for: $0) }, [0xC0, 0x1E, 0x05])
        XCTAssertEqual(reloaded.ini["SET", "P76ESW"], "-64")
    }

    // MARK: Logos

    /// 10 × 3 fixture: diagonal and a bar.
    let fixtureBitmap = MonoBitmap(rows: ["#........#", ".#.......#", "..#......#"])

    func testFSQDownload() throws {
        let steps = try POSLogo.fsqDownload(fixtureBitmap)
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].pause, .milliseconds(900))
        let data = steps[0].data
        // x = ceil8(10)/8 = 2, y = ceil8(3)/8 = 1; 16 columns × 1 byte; trailer 00 00 00.
        XCTAssertEqual(data.count, 7 + 16 + 3)
        XCTAssertEqual(data.prefix(7).hexString, "1C 71 01 02 00 01 00")
        XCTAssertEqual(data[7..<23].hexString, "80 40 20 00 00 00 00 00 00 E0 00 00 00 00 00 00")
        XCTAssertEqual(data.suffix(3), Data([0, 0, 0]))
    }

    func testFSPPrintAndClear() {
        XCTAssertEqual(POSLogo.fspPrint(scale: .doubleBoth, cut: false).map(\.hexString),
                       ["1B 40 1B 61 01 1D 54 1C 70 01 33 1B 40 00", "0A 0A 0A 0A 0A 0A 00"])
        XCTAssertEqual(POSLogo.fspPrint(scale: .normal, cut: true).map(\.hexString),
                       ["1B 40 1B 61 01 1D 54 1C 70 01 30 1B 40 00", "0A 0A 0A 0A 0A 0A 00", "1D 56 01 00 0A 0A 00"])
        XCTAssertEqual(POSLogo.fsqClear.hexString, "1C 71 01 01 00 01 00 00 00 00 00 00 00 00 00")
    }

    func testMultiLogoDownload() throws {
        let second = MonoBitmap(rows: ["#"])
        let steps = try POSLogo.fsqMultiDownload([fixtureBitmap, second])
        XCTAssertEqual(steps.map(\.data.count), [3, 4 + 16, 4 + 8])
        XCTAssertEqual(steps[0].data.hexString, "1C 71 02")
        XCTAssertEqual(steps[1].data.prefix(4).hexString, "02 00 01 00")
        XCTAssertEqual(steps[2].data.hexString, "01 00 01 00 80 00 00 00 00 00 00 00")
        XCTAssertEqual(steps.map(\.pause), [.zero, .milliseconds(200), .milliseconds(200)])
        XCTAssertThrowsError(try POSLogo.fsqMultiDownload([])) { XCTAssertEqual($0 as? POSError, .noPictures) }
    }

    func testGS8LDownloadLengths() throws {
        let original = try POSLogo.gs8LDownload(fixtureBitmap, kc1: 0x20, kc2: 0x20)
        // Row-major: ceil8(10)/8 = 2 bytes × 3 rows = 6 bytes; p = 6 + 9 = 15.
        XCTAssertEqual(original.hexString,
                       "1D 38 4C 0F 00 00 00 30 43 30 20 20 01 10 00 03 00 31 80 40 40 40 20 40")
        let standard = try POSLogo.gs8LDownload(fixtureBitmap, kc1: 0x20, kc2: 0x20, standardLength: true)
        XCTAssertEqual(standard[3], 17)
        XCTAssertEqual(standard.count, original.count)
        XCTAssertEqual(standard.uint32LE(at: 3), UInt32(6 + 11))
        XCTAssertThrowsError(try POSLogo.gs8LDownload(fixtureBitmap, kc1: 31, kc2: 0)) {
            XCTAssertEqual($0 as? POSError, .invalidKeyCode)
        }
        XCTAssertThrowsError(try POSLogo.gs8LDownload(fixtureBitmap, kc1: 127, kc2: 0))
        // h multiple of 8 (the original's overflow case) produces exactly h rows.
        let eight = MonoBitmap(width: 9, height: 8)
        XCTAssertEqual(try POSLogo.gs8LDownload(eight, kc1: 65, kc2: 0).count, 18 + 2 * 8)
    }

    func testGSLPrintAndClear() throws {
        XCTAssertEqual(try POSLogo.gsLPrint(kc1: 0x20, kc2: 0x21, scale: .doubleWidth, cut: true).map(\.hexString), [
            "1B 40 1B 61 01 1D 54 1D 28 4C 06 00 30 45 20 21 02 01", "0A 0A 0A 0A 0A 0A 00", "1D 56 01 00 0A 0A 00",
        ])
        XCTAssertEqual(try POSLogo.gsLPrint(kc1: 65, kc2: 0, scale: .doubleHeight, cut: false)[0].suffix(2), Data([1, 2]))
        XCTAssertEqual(try POSLogo.gsLClear(kc1: 0x20, kc2: 0x20).hexString, "1D 28 4C 04 00 30 42 20 20")
        XCTAssertEqual(POSLogo.gsLClearAll.hexString, "1D 28 4C 05 00 30 41 43 4C 52")
    }

    func testRasterPrint() throws {
        let data = try POSLogo.rasterPrint(fixtureBitmap, minimumWidth: 8)
        XCTAssertEqual(data.hexString, "1D 76 30 00 02 00 03 00 80 40 40 40 20 40")
        XCTAssertThrowsError(try POSLogo.rasterPrint(fixtureBitmap, minimumWidth: 384)) {
            XCTAssertEqual($0 as? POSError, .bitmapNarrowerThanPrintWidth(width: 10, required: 384))
        }
    }

    /// The COLORREF threshold: black when 0x00BBGGRR < 8,000,000 (blue below 0x7A).
    func testColorRefThreshold() throws {
        let colors: [(r: UInt8, g: UInt8, b: UInt8, black: Bool)] = [
            (0, 0, 0, true), (255, 255, 0x79, true), (0, 0, 0x7A, true), (255, 255, 0x7A, false),
            (0, 0, 0x7B, false), (255, 255, 255, false), (255, 0, 0, true),
        ]
        var rgba: [UInt8] = []
        for c in colors { rgba += [c.r, c.g, c.b, 255] }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let image = CGImage(width: colors.count, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: colors.count * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pos-threshold-\(UUID().uuidString).bmp")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.bmp.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let loaded = try POSBitmap.load(contentsOf: url)
        XCTAssertEqual((0..<colors.count).map { loaded.bitmap[$0, 0] }, colors.map(\.black))
    }

    func testSampleLogos() throws {
        let pattern = try POSBitmap.load(contentsOf: XCTUnwrap(POSSamples.url("Pattern", extension: "bmp")))
        XCTAssertEqual(pattern.width, 384)
        XCTAssertEqual(pattern.height, 96)
        XCTAssertEqual(pattern.reportedSize, 12 * 384)
        // The 1-dot border: every corner black, the first interior dot white.
        for (x, y) in [(0, 0), (383, 0), (0, 95), (383, 95)] { XCTAssertTrue(pattern.bitmap[x, y], "\(x),\(y)") }
        XCTAssertFalse(pattern.bitmap[1, 1])
        let logo = try POSBitmap.load(contentsOf: XCTUnwrap(POSSamples.url("Logo", extension: "bmp")))
        XCTAssertEqual(logo.width, 172)
        XCTAssertEqual(logo.height, 172)
        XCTAssertTrue(logo.bitmap.pixels.contains(true))
        XCTAssertFalse(logo.bitmap[0, 0])
        let download = try POSLogo.fsqDownload(logo.bitmap)[0].data
        XCTAssertEqual(download.count, 7 + 176 * 176 / 8 + 3)
        XCTAssertThrowsError(try POSBitmap.load(contentsOf: URL(fileURLWithPath: "/nonexistent.bmp"))) {
            XCTAssertEqual($0 as? POSError, .bitmapLoadFailed)
        }
    }
}
