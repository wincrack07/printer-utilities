import XCTest
import PrinterKit

final class CommandTests: XCTestCase {
    typealias E = ESCPOS
    let image = MonoBitmap(rows: ["#.",".#"])
    func testControls() throws {
        XCTAssertEqual(E.initialize + E.lineFeed + E.feed(lines: 4) + E.feed(dots: 200), Data([27,64,10,27,100,4,27,74,200]))
        XCTAssertEqual(E.cut(.full) + E.cut(.partial, feed: 0), Data([29,86,0,29,86,66,0]))
        XCTAssertEqual(E.drawerKick(.pin2) + E.drawerKick(.pin5, on: 1, off: 2), Data([27,112,0,30,255,27,112,1,1,2]))
        XCTAssertEqual(E.align(.center) + E.bold(true) + E.underline(.double), Data([27,97,1,27,69,1,27,45,2]))
        XCTAssertEqual(try E.size(width: 3, height: 8) + E.codePage(16) + E.realTimeStatus(.paper), Data([29,33,39,27,116,16,16,4,4]))
        XCTAssertThrowsError(try E.size(width: 0, height: 1))
    }

    func testBarcodes() throws {
        let strings = ["01234567890","01234567890","012345678901","0123456","ABC","12","B123B","xyz","{B01"]
        for (i, type) in E.Barcode.allCases.enumerated() {
            let d = Data(strings[i].utf8)
            XCTAssertEqual(try E.barcode(type, data: d, hri: .below, font: .b),
                           Data([29,72,2,29,102,1,29,119,3,29,104,128,29,107,UInt8(65+i),UInt8(d.count)]) + d)
        }
        XCTAssertThrowsError(try E.barcode(.itf, data: Data("123".utf8)))
        XCTAssertThrowsError(try E.barcode(.code39, data: Data([65]), width: 7))
        XCTAssertThrowsError(try E.barcode(.code128, data: Data([65])))
    }

    func testSymbols() throws {
        XCTAssertEqual(try E.qrCode(Data([65]), errorCorrection: .high).hexString,
            "1D 28 6B 04 00 31 41 32 00 1D 28 6B 03 00 31 43 04 1D 28 6B 03 00 31 45 33 1D 28 6B 04 00 31 50 30 41 1D 28 6B 03 00 31 51 30")
        XCTAssertEqual(try E.pdf417(Data([65,66])).hexString,
            "1D 28 6B 03 00 30 41 00 1D 28 6B 03 00 30 42 00 1D 28 6B 03 00 30 43 03 1D 28 6B 03 00 30 44 03 1D 28 6B 04 00 30 45 30 32 1D 28 6B 03 00 30 46 00 1D 28 6B 05 00 30 50 30 41 42 1D 28 6B 03 00 30 51 30")
        XCTAssertThrowsError(try E.qrCode(Data([0]), moduleSize: 17))
        XCTAssertThrowsError(try E.pdf417(Data([0]), rows: 2))
    }

    func testImages() throws {
        for (i, mode) in E.Scale.allCases.enumerated() {
            XCTAssertEqual(try E.raster(image, scale: mode), Data([29,118,48,UInt8(i),1,0,2,0,128,64]))
            XCTAssertEqual(try E.printNV(7, scale: mode), Data([28,112,7,UInt8(i)]))
        }
        XCTAssertEqual(try E.bitImage(image), Data([27,51,24,27,42,33,2,0,128,0,0,64,0,0,10,27,50]))
        XCTAssertEqual(try E.bitImage(image, mode: .single8), Data([27,51,8,27,42,0,2,0,128,64,10,27,50]))
        XCTAssertEqual(try E.defineNV([image]), Data([28,113,1,1,0,1,0,128,64,0,0,0,0,0,0]))
        XCTAssertThrowsError(try E.defineNV([]))
        XCTAssertThrowsError(try E.printNV(256))
        XCTAssertThrowsError(try E.raster(MonoBitmap(rows: [])))
    }

    func testGraphics() throws {
        let key: (UInt8, UInt8) = (32,65)
        let body = Data([48,67,48,32,65,1,8,0,2,0,49,128,64])
        XCTAssertEqual(try E.storeGraphic(image, key: key), Data([29,56,76,13,0,0,0]) + body)
        XCTAssertEqual(try E.storeGraphic(image, key: key, format: .gsParenL), Data([29,40,76,13,0]) + body)
        XCTAssertEqual(try E.printGraphic(key: key, scale: .doubleHeight), Data([29,40,76,6,0,48,69,32,65,1,2]))
        XCTAssertEqual(try E.printGraphic(key: key, format: .gs8L), Data([29,56,76,6,0,0,0,48,69,32,65,1,1]))
        XCTAssertThrowsError(try E.printGraphic(key: (31,32)))
        XCTAssertThrowsError(try E.storeGraphic(MonoBitmap(width: 640, height: 1000), key: key, format: .gsParenL))
    }
}
