import PrinterKit
import XCTest

@testable import G80Core

/// Every G80 write has a finite deadline derived from its size at the slowest supported link
/// (9600 baud), and a write that could not finish within 30 minutes is refused before the
/// port is opened.
final class DeadlineTests: XCTestCase {
  let ok = Data(hex: "1F 1B 1F 48 46 10 04 00 3F")!

  func testTheDeadlineFollowsTheSizeUpToThirtyMinutes() {
    XCTAssertEqual(Session.writeDeadline(bytes: 15), .seconds(10))
    XCTAssertEqual(Session.writeDeadline(bytes: 184_327), .seconds(214))
    XCTAssertEqual(Session.writeDeadline(bytes: Session.largestWrite), .seconds(1_800))
  }

  func testAWriteTooLargeForThirtyMinutesIsRefusedBeforeAnything() async {
    for kind in Interface.allCases {
      let mock = MockTransport(replies: [ok])
      do {
        try await Session(mock, kind: kind).send([Data([0x1C, 0x71]) + Data(count: Session.largestWrite)], frame: true)
        XCTFail("sent")
      } catch {
        XCTAssertEqual(error as? G80Error, .tooLarge)
      }
      let writes = await mock.writes
      XCTAssertTrue(writes.isEmpty, "nothing opened or written")
    }
    let mock = MockTransport(replies: [ok])
    try? await Session(mock, kind: .usb).send([Data(count: Session.largestWrite)], frame: true)
    XCTAssertEqual(mock.bytesWritten, G80.live.count + Session.largestWrite, "the largest write allowed is sent")
  }
}
