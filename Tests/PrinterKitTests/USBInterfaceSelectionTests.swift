import XCTest
@testable import PrinterKit

/// Interface and alternate-setting choice over synthetic descriptors; no device is opened.
final class USBInterfaceSelectionTests: XCTestCase {
    private func interface(_ number: UInt8, alt: UInt8, _ cls: UInt8, _ sub: UInt8, _ proto: UInt8, endpoints: UInt8) -> [UInt8] {
        [9, 4, number, alt, endpoints, cls, sub, proto, 0]
    }
    private func bulk(_ address: UInt8) -> [UInt8] { [7, 5, address, 2, 0x40, 0, 0] }
    private func interrupt(_ address: UInt8) -> [UInt8] { [7, 5, address, 3, 8, 0, 10] }

    private func configuration(_ body: [UInt8]...) -> Data {
        let content = body.flatMap { $0 }
        let total = UInt16(9 + content.count)
        return Data([9, 2, UInt8(total & 0xFF), UInt8(total >> 8), 2, 1, 0, 0xC0, 50] + content)
    }

    func testBidirectionalAlternateIsPreferredAndIPPExcluded() {
        // Interface 0: alt 0 write-only, alt 1 bidirectional, alt 2 IPP over USB.
        let config = configuration(
            interface(0, alt: 0, 7, 1, 1, endpoints: 1), bulk(0x01),
            interface(0, alt: 1, 7, 1, 2, endpoints: 2), bulk(0x02), bulk(0x82),
            [5, 0x24, 1, 2, 3], // class-specific descriptor in between is skipped
            interface(0, alt: 2, 7, 1, 4, endpoints: 2), bulk(0x03), bulk(0x83),
            interface(1, alt: 0, 3, 0, 0, endpoints: 1), interrupt(0x84))
        let alternates = USBInterfaceSelection.alternates(configuration: config)
        XCTAssertEqual(alternates.map(\.alternateSetting), [0, 1, 2, 0])
        XCTAssertEqual(alternates[1].bulkOut, 0x02)
        XCTAssertEqual(alternates[1].bulkIn, 0x82)
        XCTAssertNil(alternates[3].bulkOut, "interrupt endpoints are not bulk")
        let chosen = USBInterfaceSelection.choose(alternates, interfaceNumber: 0)
        XCTAssertEqual(chosen?.alternateSetting, 1)
        XCTAssertEqual(chosen?.framing, .bidirectional)
        XCTAssertNil(USBInterfaceSelection.choose(alternates, interfaceNumber: 1), "HID interface is not a printer")
    }

    func testWriteOnlyAlternateIsAllowedWhenNothingBetterExists() {
        let config = configuration(interface(0, alt: 0, 7, 1, 1, endpoints: 1), bulk(0x01))
        let chosen = USBInterfaceSelection.choose(USBInterfaceSelection.alternates(configuration: config), interfaceNumber: 0)
        XCTAssertEqual(chosen?.framing, .unidirectional)
        XCTAssertNil(chosen?.bulkIn)
    }

    func testIPPOnlyAndUnknownFramingsAreNotPrinters() {
        let config = configuration(
            interface(0, alt: 0, 7, 1, 4, endpoints: 2), bulk(0x01), bulk(0x81),
            interface(1, alt: 0, 7, 1, 3, endpoints: 2), bulk(0x02), bulk(0x82),
            interface(2, alt: 0, 7, 2, 2, endpoints: 2), bulk(0x03), bulk(0x83),
            interface(3, alt: 0, 7, 1, 0xFF, endpoints: 2), bulk(0x04), bulk(0x84))
        let alternates = USBInterfaceSelection.alternates(configuration: config)
        for number in UInt8(0)...3 { XCTAssertNil(USBInterfaceSelection.choose(alternates, interfaceNumber: number), "\(number)") }
        XCTAssertNil(USBInterfaceSelection.framing(class: 7, subclass: 1, protocol: 4))
        XCTAssertNil(USBInterfaceSelection.framing(class: 7, subclass: 1, protocol: 3))
        XCTAssertNil(USBInterfaceSelection.framing(class: 3, subclass: 1, protocol: 2))
        XCTAssertEqual(USBInterfaceSelection.framing(class: 7, subclass: 1, protocol: 2), .bidirectional)
        XCTAssertEqual(USBInterfaceSelection.framing(class: 7, subclass: 1, protocol: 1), .unidirectional)
    }

    func testBidirectionalWithoutBulkInRanksAsWriteOnly() {
        let config = configuration(
            interface(0, alt: 0, 7, 1, 2, endpoints: 1), bulk(0x01),
            interface(0, alt: 1, 7, 1, 1, endpoints: 1), bulk(0x02))
        let chosen = USBInterfaceSelection.choose(USBInterfaceSelection.alternates(configuration: config), interfaceNumber: 0)
        XCTAssertEqual(chosen?.alternateSetting, 0, "lowest usable alternate when none can read")
        XCTAssertNil(chosen?.bulkIn)
    }

    func testTruncatedDescriptorsStopParsing() {
        var config = configuration(interface(0, alt: 0, 7, 1, 2, endpoints: 2), bulk(0x01), bulk(0x81))
        config.append(contentsOf: [9, 4, 1]) // cut short
        let alternates = USBInterfaceSelection.alternates(configuration: config)
        XCTAssertEqual(alternates.count, 1)
        XCTAssertTrue(USBInterfaceSelection.alternates(configuration: Data([0, 0, 0])).isEmpty)
    }

    func testWriteOnlyErrorExplainsItself() {
        let error = TransportError.writeOnly("USB")
        XCTAssertEqual(error.errorDescription, "This printer is write-only on USB. Actions that need a reply cannot run.")
    }

    // MARK: Attach identity (second review, finding 5)

    func testOpeningMatchesTheAttachBySessionOrRegistryEntry() {
        let a = USBPrinter(vendorID: 1, productID: 1, locationID: 0x0130_0000, interfaceNumber: 0, registryEntryID: 101)
        let b = USBPrinter(vendorID: 2, productID: 2, locationID: 0x0130_0000, interfaceNumber: 0, registryEntryID: 202)
        let pinnedA = USBPrinterTransport.Match(printer: a)
        XCTAssertTrue(pinnedA.accepts(a))
        XCTAssertFalse(pinnedA.accepts(b), "another attach on the same port and interface")
        let s1 = USBPrinter(vendorID: 1, productID: 1, locationID: 0x0130_0000, sessionID: 7, registryEntryID: 101)
        let s2 = USBPrinter(vendorID: 1, productID: 1, locationID: 0x0130_0000, sessionID: 8, registryEntryID: 101)
        XCTAssertFalse(USBPrinterTransport.Match(printer: s1).accepts(s2))
        // A printer with no attach identity cannot be pinned, so nothing is opened for it.
        let unidentified = USBPrinter(vendorID: 1, productID: 1, locationID: 0x0130_0000)
        XCTAssertFalse(USBPrinterTransport.Match(printer: unidentified).accepts(unidentified))
        // The wildcard initializer still opens the first printer.
        XCTAssertTrue(USBPrinterTransport.Match(locationID: nil, interfaceNumber: nil).accepts(b))
    }
}
