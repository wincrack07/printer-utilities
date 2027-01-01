import XCTest
import PrinterKit
@testable import UtilitiesCore

final class ToolSuggestionTests: XCTestCase {
    /// GigaDevice makes the MCU, not the printer: its VID alone is weak evidence, used only
    /// when the device reports no product or manufacturer string.
    func testGigaDeviceVendorIsAWeakMatch() {
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: nil, product: nil), .g80)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: "", product: " "), .g80)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: "GD32", product: "Printer"), .pos)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: nil, product: "POS-80"), .pos)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: "GigaDevice", product: nil), .pos)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E9, manufacturer: "GD32", product: "GP-G80"), .g80)
    }

    func testGainschaManufacturerSuggestsG80() {
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x1234, manufacturer: "Gainscha", product: "Printer"), .g80)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x1234, manufacturer: "ZHUHAI GAINSCHA Co.", product: nil), .g80)
    }

    func testG80ProductTokenSuggestsG80() {
        for product in ["G80", "GP-G80", "g80 printer", "Printer G80/USB"] {
            XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x0483, manufacturer: nil, product: product), .g80, product)
        }
    }

    func testOtherPrintersSuggestPOS() {
        for product in ["POS-80", "G800", "XG80C", "TM-T20", "", "Printer"] {
            XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x0416, manufacturer: "Winbond", product: product), .pos, product)
        }
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x04B8, manufacturer: nil, product: nil), .pos)
        XCTAssertEqual(ToolSuggestion.tool(vendorID: 0x28E8, manufacturer: "Gprinter", product: "GP-80250"), .pos)
    }

    func testPrinterOverloadAndDetailName() {
        let printer = USBPrinter(vendorID: 0x28E9, productID: 0x0001, serialNumber: "A1", product: "G80",
                                 manufacturer: "Gainscha", locationID: 0x01100000)
        XCTAssertEqual(ToolSuggestion.tool(for: printer), .g80)
        XCTAssertEqual(printer.detailName, "G80 · Gainscha · SN A1")
        let bare = USBPrinter(vendorID: 0x0416, productID: 0x5011, locationID: 0x02000000, interfaceNumber: 1)
        XCTAssertEqual(bare.detailName, "0416:5011 · 02000000/1")
    }
}
