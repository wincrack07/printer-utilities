import XCTest
import PrinterKit

final class DiscoveryTests: XCTestCase {
    func testSerialDiscovery() async throws {
        let ports = try await SerialTransport.discover()
        XCTAssertTrue(ports.allSatisfy { $0.path.hasPrefix("/dev/cu.") })
    }

    func testUSBDiscovery() async throws {
        let list = try await USBPrinterTransport.discover()
        XCTAssertTrue(list.allSatisfy { !$0.id.isEmpty })
        var notifications = USBPrinterTransport.devices().makeAsyncIterator()
        let initial = await notifications.next()
        XCTAssertNotNil(initial)
    }

    func testHIDDiscovery() async {
        let devices = await HIDTransport.discover()
        XCTAssertTrue(devices.allSatisfy { $0.vendorID == 0x28e9 && $0.productID == 0x028b })
    }

    func testHIDReports() throws {
        let data = Data([3]) + Data(0..<62)
        let frame = try HIDTransport.report(data, id: 1, size: 64)
        XCTAssertEqual(frame, Data([1]) + data)
        XCTAssertEqual(try HIDTransport.report(Data([4]), id: 1, size: 4), Data([1,4,0,0]))
        XCTAssertEqual(try HIDTransport.report(Data([9]), id: 0, size: 3), Data([9,0,0]))
        XCTAssertThrowsError(try HIDTransport.report(data, id: 1, size: 63))
    }
}
