import PrinterKit
import XCTest

@testable import G80Core

final class FlowTests: XCTestCase {
  let ok = Data(hex: "1F 1B 1F 48 46 10 04 00 3F")!

  func testProbe() async throws {
    for kind in Interface.allCases {
      let mock = MockTransport(replies: [kind.echo, ok], maxRead: 1)
      let client = Session(mock, kind: kind)
      try await client.test()
      try await client.send([G80.restart])
      let writes = await mock.writes
      let open = await mock.isOpen
      XCTAssertEqual(writes, [kind.probe, G80.live, G80.restart])
      XCTAssertFalse(open)
    }
    let mock = MockTransport()
    try await Session(mock, kind: .usb).feedAndCut()
    let writes = await mock.writes
    XCTAssertEqual(writes, [G80.feed, G80.cut])
    XCTAssertEqual(Interface.bauds, [9600, 19200, 38400, 115200])
  }

  func testProbeRejectsBadOrShortResponses() async {
    for (kind, data) in [(Interface.serial, Data(count: 9)), (.usb, Data([31]))] {
      let mock = MockTransport(replies: [data])
      do {
        try await Session(mock, kind: kind, timeout: .milliseconds(15)).send([G80.restart])
        XCTFail("Bad gate")
      } catch {}
      let writes = await mock.writes
      let open = await mock.isOpen
      XCTAssertEqual(writes, [G80.live])
      XCTAssertFalse(open)
    }
  }

  func testTimers() async throws {
    let mock = MockTransport(replies: [ok, Data(), ok, Data(count: 13)], maxRead: 1)
    let client = Session(mock, kind: .ethernet)
    let tick = try await client.tick()
    XCTAssertTrue(tick.faults.isEmpty)
    // Print data gets no reply. A timed Ethernet send must not wait for one.
    let start = ContinuousClock.now
    try await client.timedSend(Data([65]))
    XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
    let open = await mock.isOpen
    XCTAssertTrue(open)
    await client.stop()
    let closed = await mock.isOpen
    XCTAssertFalse(closed)
    _ = try await client.status()
    let writes = await mock.writes
    XCTAssertEqual(writes, [G80.live, Data([65]), G80.live, G80.detail])
  }

  func testBatch() async throws {
    let values: [[UInt8]] = [
      [192, 168, 1, 2], [192, 168, 1, 1], [0, 71, 80, 1, 2, 3], [9], [2], [1], [3], [1], [1], [55],
      [2],
      [1], [1], [1], [1], [6], [1, 44], [10], [1], [1], [1], [1], [1], [1], [1], [0], [127],
      [1, 3, 7],
    ]
    let replies = zip(Parameter.allCases, values).map { field, value in
      Data(count: 5) + field.key + Data([0]) + Data(value)
    }
    let mock = MockTransport(replies: [ok] + replies + [ok], maxRead: 2)
    let session = Session(mock, kind: .serial)
    var p = try await session.readAll(Parameters())
    XCTAssertEqual(p.ip, "192.168.1.2")
    XCTAssertEqual(p.gateway, "192.168.1.1")
    XCTAssertEqual(p.mac, "00:47:50:01:02:03")
    XCTAssertEqual(p.dip.baud, 2)
    XCTAssertEqual(p.encoding, .big5)
    let expected = [
      9, 1, 1, 3, 1, 1, CodePage.all.firstIndex { $0.id == 55 }!, 1, 1, 1, 1, 1, 2, 2, 9, 1, 1, 1,
      1, 1, 1, 1, 0,
    ]
    XCTAssertEqual(Parameter.choices.compactMap { p.indices[$0] }, expected)
    let packets = try p.writes()
    XCTAssertEqual(packets.count, 28)
    try await session.send(packets)
    let writes = await mock.writes
    XCTAssertEqual(writes, [G80.live] + Parameter.allCases.map(\.read) + [G80.live] + packets)
    p.selected = []
    XCTAssertEqual(try p.writes(), [try p.dip.packet()])
    p.indices[.dip] = 1
    XCTAssertTrue(try p.writes().isEmpty)
    p.selected = Parameter.selectable
    XCTAssertEqual(try p.writes().count, 27)
  }

  func testMaintenance() async throws {
    let mock = MockTransport(replies: [ok, Data(), Data(), ok, Data(count: 30)])
    let client = Session(mock, kind: .usb)
    _ = try await client.clear([.empty, .feed])
    try await client.cuts("2")
    try await client.cuts("-1")
    let writes = await mock.writes
    XCTAssertEqual(
      writes,
      [G80.live, Counter.feed.clear, Counter.empty.clear, G80.live, G80.counters, G80.cut, G80.cut])
    let factory = MockTransport(replies: [ok, Data(), ok, Data(), ok])
    let packet = try Parameter.density.setting(1)
    try await Session(factory, kind: .usb).factory([packet])
    let stages = await factory.writes
    XCTAssertEqual(
      stages, [G80.live, G80.clearAll, G80.live, packet, G80.live, PrinterTest.long.packet])
  }

  func testLogo() async throws {
    let mock = MockTransport(replies: [ok], maxWrite: 3)
    let session = Session(mock, kind: .usb)
    let packet = try G80.logos([MonoBitmap(rows: ["#", ".", "#"])])
    try await session.send([packet])
    let printJob = try G80.printLogo("1", scale: 0)
    try await session.send([printJob], skipUSBProbe: true)
    let bytes = await mock.writes.reduce(Data(), +)
    XCTAssertEqual(bytes, G80.live + packet + printJob)
  }

  /// A logo definition is one frame: Cancel during the probe sends none of it; Cancel after
  /// its first byte still sends all of it.
  func testALogoDefinitionIsOneFrame() async throws {
    let packet = try G80.logos([MonoBitmap(width: 64, height: 64)])
    let probing = MockTransport(replies: [ok], maxWrite: 1, holdAfter: 2)
    let early = Task { try await Session(probing, kind: .usb).send([packet], frame: true) }
    while !probing.holding { try await Task.sleep(for: .milliseconds(2)) }
    early.cancel()
    do { try await early.value; XCTFail() } catch {}
    probing.releaseHold()
    XCTAssertEqual(probing.bytesWritten, 2, "nothing of the definition")

    let sending = MockTransport(replies: [ok], maxWrite: 1, holdAfter: G80.live.count + 100)
    let late = Task { try await Session(sending, kind: .usb).send([packet], frame: true) }
    while !sending.holding { try await Task.sleep(for: .milliseconds(2)) }
    late.cancel()
    sending.releaseHold()
    try await late.value
    XCTAssertEqual(sending.written, G80.live + packet)
  }

  /// A timed send's check runs after the port is open and right before the write; a refusal
  /// sends nothing.
  func testTimedSendChecksRightBeforeTheWrite() async throws {
    let mock = MockTransport()
    let session = Session(mock, kind: .usb)
    struct Stopped: Error {}
    do {
      try await session.timedSend(Data([0x51])) { throw Stopped() }
      XCTFail()
    } catch is Stopped {}
    XCTAssertTrue(mock.written.isEmpty)
    try await session.timedSend(Data([0x51])) {}
    XCTAssertEqual(mock.written, Data([0x51]))
    await session.stop()
  }

  func testProfile() throws {
    var p = Parameters()
    XCTAssertThrowsError(try p.profile())
    p.ip = "192.168.1.2"
    p.gateway = "192.168.1.1"
    p.mac = "00:47:50:01:02:03"
    for field in Parameter.choices { p.indices[field] = field.options.count - 1 }
    p.dip = DIP(0x51)
    p.beep = CutBeep(enabled: 1, count: 6, duration: 3)
    let data = try p.profile()
    XCTAssertEqual(Array(data.suffix(23).prefix(6)), [1, 0, 0, 0, 1, 0])
    var restored = Parameters()
    try restored.load(data)
    XCTAssertEqual(restored, p)
    restored.selected = []
    try restored.load(data)
    XCTAssertTrue(restored.selected.isEmpty)
    XCTAssertThrowsError(try restored.load(data.dropLast()))
    XCTAssertThrowsError(try restored.load(Data([1]) + data))
    XCTAssertThrowsError(try restored.load(data + Data([0])))
  }

  func testPreferences() throws {
    let key = UUID().uuidString
    let defaults = UserDefaults(suiteName: key)!
    defer { defaults.removePersistentDomain(forName: key) }
    XCTAssertEqual(Preferences.host(in: defaults), "")
    Preferences.save("10.1.2.3", in: defaults)
    XCTAssertEqual(Preferences.host(in: defaults), "10.1.2.3")
    XCTAssertNoThrow(try Administrator.check(""))
    XCTAssertThrowsError(try Administrator.check("wrong"))
    var admin = Administrator.active
    admin.expire(idle: 600, inactive: 0)
    XCTAssertEqual(admin, .active)
    admin.expire(idle: 0, inactive: 601)
    XCTAssertEqual(admin, .locked)
  }

  func testFirmware() async throws {
    // Data at the G80 application start, 0x08004000.
    let line = ":020000040800F2\r\n:10400000000102030405060708090A0B0C0D0E0F38\r\n"
    let hex = try Firmware(hex: line + ":00000001FF")
    XCTAssertEqual(hex.bytes, Data(0...15))
    XCTAssertEqual(Array(hex.blocks()).first, (Data([3]) + hex.bytes).fixedLength(63))
    XCTAssertThrowsError(try Firmware(binary: Data()))
    XCTAssertThrowsError(try Firmware(hex: line))
    XCTAssertThrowsError(try Firmware(hex: ":00000001FF"))
    XCTAssertThrowsError(try Firmware(hex: line + ":0000000100"))
    let image = try Firmware(binary: Data(0...62))
    XCTAssertEqual(image.erase.hexString, "02 00 40 00 08 00 3F 00 00 00")
    let mock = MockTransport(replies: [Data([0]), Data([1]), Data(), Data([2])])
    let updater = Updater(mock, inputSize: 64, outputSize: 64, delay: { _ in })
    try await updater.flash(image)
    let writes = await mock.writes
    let open = await mock.isOpen
    XCTAssertFalse(open)
    XCTAssertEqual(
      writes,
      [Data([1]), image.erase, Data([3]) + Data(0...61), Data([3, 62]) + Data(1...61), Data([4])])
    let report = try HIDTransport.report(writes[2], id: 1, size: 64)
    XCTAssertEqual(report, Data([1, 3]) + Data(0...61))
  }

  func testFirmwareFailure() async throws {
    let image = try Firmware(binary: Data([1]))
    for (size, replies, count) in [(63, [UInt8](), 0), (64, [0, 0], 2), (64, [0, 1, 1], 3)] {
      let mock = MockTransport(replies: replies.map { Data([$0]) })
      do {
        try await Updater(mock, inputSize: 64, outputSize: size, delay: { _ in }).flash(image)
        XCTFail("Expected failure")
      } catch {}
      let writes = await mock.writes
      let open = await mock.isOpen
      XCTAssertFalse(open)
      XCTAssertEqual(writes.count, count)
    }
  }
}

extension FlowTests {
  func testPartialBatch() async throws {
    var p = Parameters()
    p.selected = [.clients, .density]
    p.indices[.clients] = 1
    let mock = MockTransport(replies: [
      ok, Parameter.clients.key + Data(count: 7),
      Parameter.density.key + Data(count: 6) + Data([10]),
    ])
    let result = try await Session(mock, kind: .usb).readSelected(p)
    XCTAssertEqual(result.rejected, [.clients])
    XCTAssertEqual(result.form.indices[.clients], 1)
    XCTAssertEqual(result.form.indices[.density], 9)
  }

  func testFirmwareOptionTimeout() async throws {
    let mock = MockTransport()
    let image = try Firmware(binary: Data([1, 2]))
    do {
      try await Updater(mock, inputSize: 64, outputSize: 64, delay: { _ in }).flash(image)
      XCTFail("Must wait for option response")
    } catch TransportError.timeout(_, let expected, let count, _) {
      XCTAssertEqual(expected, 1)
      XCTAssertEqual(count, 0)
    }
    let writes = await mock.writes
    let open = await mock.isOpen
    XCTAssertEqual(writes, [Data([1])])
    XCTAssertFalse(open)
  }

  func testSessionExclusion() async throws {
    let mock = MockTransport()
    let client = Session(mock, kind: .usb)
    let pending = Task { try await client.tick() }
    for _ in 0..<100 where await mock.writes.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
    do {
      try await client.send([G80.restart])
      XCTFail("Reentry must be rejected")
    } catch G80Error.busy {}
    await mock.enqueueInput(ok)
    _ = try await pending.value
    await client.stop()
    let writes = await mock.writes
    XCTAssertEqual(writes, [G80.live])
  }
}
