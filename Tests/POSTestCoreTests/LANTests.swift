import XCTest
import PrinterKit
@testable import POSTestCore

/// LAN packet layouts and flows (rows 7–15, 137–144).
final class LANTests: XCTestCase {
    let mac: [UInt8] = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55]

    func testFoundReplyLayout() throws {
        let reply = foundReply(mac: mac, ip: [192, 168, 1, 50], dhcp: true)
        XCTAssertEqual(reply.count, 34)
        let device = try XCTUnwrap(AutoIP.parseReply(reply))
        XCTAssertEqual(device.macText, "00-11-22-33-44-55")
        XCTAssertEqual(device.reserved, [0xAA, 0xBB])
        XCTAssertEqual(device.ip.description, "192.168.1.50")
        XCTAssertEqual(device.mask.description, "255.255.255.0")
        XCTAssertEqual(device.gateway.description, "192.168.1.1")
        XCTAssertEqual(device.port, 9100)
        XCTAssertTrue(device.dhcp)
        XCTAssertNotNil(AutoIP.parseReply(foundReply(mac: mac, ip: [1, 2, 3, 4], prefix: "xp0001found")))
        XCTAssertNil(AutoIP.parseReply(reply.dropLast()))
        XCTAssertNil(AutoIP.parseReply(foundReply(mac: mac, ip: [1, 2, 3, 4], prefix: "XP0001FOUNX")))
        XCTAssertNil(AutoIP.parseReply(AutoIP.findPacket))
    }

    func testSavePacketLayout() throws {
        let packet = AutoIP.savePacket(mac: mac, ip: IPv4Octets(10, 0, 0, 9), mask: IPv4Octets(255, 255, 255, 0),
                                       gateway: IPv4Octets(10, 0, 0, 1), dhcp: true)
        XCTAssertEqual(packet.count, 33)
        XCTAssertEqual(String(decoding: packet.prefix(10), as: UTF8.self), "XP0001SAVE")
        XCTAssertEqual(packet[10..<16], Data(mac))
        XCTAssertEqual(packet[16..<18], Data([0, 0]))
        XCTAssertEqual(packet[18..<22], Data([10, 0, 0, 9]))
        XCTAssertEqual(packet[22..<26], Data([255, 255, 255, 0]))
        XCTAssertEqual(packet[26..<30], Data([10, 0, 0, 1]))
        XCTAssertEqual(packet[30..<33], Data([0x8C, 0x23, 0x01]))
        XCTAssertEqual(AutoIP.findPacket, Data("XP0001FIND".utf8))
    }

    func testSearchDeduplicatesByMAC() async throws {
        let other: [UInt8] = [9, 9, 9, 9, 9, 9]
        let requests = Collector<(Data, String, UInt16, UInt16)>()
        let exchange: DatagramExchange = { payload, host, port, local, _ in
            requests.append((payload, host, port, local))
            return [foundReply(mac: self.mac, ip: [1, 1, 1, 1]), AutoIP.findPacket, foundReply(mac: other, ip: [2, 2, 2, 2]),
                    foundReply(mac: self.mac, ip: [3, 3, 3, 3])]
        }
        let devices = try await AutoIP.search(exchange: exchange)
        XCTAssertEqual(devices.map(\.macText), ["00-11-22-33-44-55", "09-09-09-09-09-09"])
        XCTAssertEqual(devices[0].ip.description, "1.1.1.1")
        XCTAssertEqual(requests.items.first?.0, AutoIP.findPacket)
        XCTAssertEqual(requests.items.first?.1, "255.255.255.255")
        XCTAssertEqual(requests.items.first?.2, 9000)
        XCTAssertEqual(requests.items.first?.3, 9000)
    }

    /// Real UDP over loopback, no broadcast.
    func testSearchOverLoopback() async throws {
        let responder = try UDPResponder(replies: [foundReply(mac: mac, ip: [127, 0, 0, 1]), foundReply(mac: mac, ip: [127, 0, 0, 1])])
        let devices = try await AutoIP.search(exchange: AutoIP.udpExchange(interface: nil), host: "127.0.0.1",
                                              port: responder.port, localPort: 0, window: .milliseconds(600))
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices.first?.ip.description, "127.0.0.1")
        XCTAssertEqual(responder.requests, [AutoIP.findPacket])
    }

    func testTestPrintText() {
        XCTAssertEqual(AutoIP.testPrintText(chinese: false), Data("Welcome use Auto Set IP\n".utf8))
        XCTAssertEqual(AutoIP.testPrintText(chinese: true).hexString, "BB B6 D3 AD CA B9 D3 C3 D7 D4 B6 AF 49 50 C9 E8 D6 C3 0A")
    }

    // MARK: Net Monitor

    func testMonitorLEDRules() throws {
        typealias L = MonitorLED
        let base: [L] = [.green, .green, .green, .green, .red, .green, .green, .green, .green, .green]
        XCTAssertEqual(NetMonitor.leds(for: Data([0, 0, 0, 0])), base)
        XCTAssertNil(NetMonitor.leds(for: Data([0, 0, 0])))
        func led(_ bytes: [UInt8], _ index: Int) -> L { NetMonitor.leds(for: Data(bytes))![index] }
        XCTAssertEqual(led([0, 0, 0x0C, 0], 8), .red)
        XCTAssertEqual(led([0, 0, 0x04, 0], 8), .red)
        XCTAssertEqual(led([0, 0x40, 0, 0], 0), .red)
        XCTAssertEqual(led([0, 0x20, 0, 0], 1), .red)
        XCTAssertEqual(led([0x40, 0, 0, 0], 5), .red)
        XCTAssertEqual(led([0x20, 0, 0, 0], 7), .red)
        XCTAssertEqual(led([0x04, 0, 0, 0], 4), .green)
        XCTAssertEqual(led([0x08, 0, 0, 0], 9), .red)
        let all = NetMonitor.leds(for: Data([0xFF, 0xFF, 0xFF, 0xFF, 0x99]))!
        XCTAssertEqual([all[2], all[3], all[6]], [.green, .green, .green])
        XCTAssertEqual(NetMonitor.lost, [L](repeating: .black, count: 9) + [.red])
    }

    func testMonitorPollsAndReconnects() async throws {
        // One status reply, then five silent polls trigger a reconnect; the second session is cut by the fake clock.
        let mock = MockTransport(replies: [Data([0x08, 0, 0, 0])])
        let factory = RecordingFactory(mock: mock)
        let sleeper = FakeSleeper(budget: 8)
        let events = Collector<NetMonitorEvent>()
        await NetMonitor.run(host: "10.0.0.5", readTimeout: .milliseconds(20), factory: factory.factory, sleeper: sleeper) { events.append($0) }
        XCTAssertEqual(factory.targets.first, .net(host: "10.0.0.5", port: 4000, connectTimeout: .seconds(1)))
        XCTAssertGreaterThanOrEqual(factory.targets.count, 2)
        let writes = await mock.writes
        XCTAssertTrue(writes.allSatisfy { $0 == NetMonitor.poll })
        XCTAssertEqual(Array(events.items.prefix(3)), [.leds(NetMonitor.allGreen), .connected,
                                                     .leds(NetMonitor.leds(for: Data([0x08, 0, 0, 0]))!)])
        XCTAssertTrue(events.items.contains(.leds(NetMonitor.lost)))
        XCTAssertEqual(events.items.suffix(2), [.leds(NetMonitor.allBlack), .stopped])
        XCTAssertTrue(sleeper.sleeps.allSatisfy { $0 == .milliseconds(100) })
    }

    func testMonitorRetriesFailedConnect() async {
        let factory = RecordingFactory { _, _ in FailingTransport() }
        let sleeper = FakeSleeper(budget: 2)
        let events = Collector<NetMonitorEvent>()
        await NetMonitor.run(host: "10.0.0.5", factory: factory.factory, sleeper: sleeper) { events.append($0) }
        XCTAssertEqual(factory.targets.count, 3)
        XCTAssertEqual(sleeper.sleeps, [.seconds(1), .seconds(1), .seconds(1)])
        XCTAssertEqual(events.items.first, .leds(NetMonitor.allBlack))
        XCTAssertEqual(events.items.last, .stopped)
    }

    // MARK: Main window tools

    func testConnectTest() async {
        let ok = RecordingFactory(mock: MockTransport())
        let success = await LANTools.connectTest(host: "10.0.0.5", factory: ok.factory, sleeper: FakeSleeper())
        XCTAssertTrue(success)
        XCTAssertEqual(ok.targets, [.net(host: "10.0.0.5", port: 9100, connectTimeout: .seconds(1))])
        let fail = RecordingFactory { _, _ in FailingTransport() }
        let sleeper = FakeSleeper()
        let failed = await LANTools.connectTest(host: "10.0.0.5", factory: fail.factory, sleeper: sleeper)
        XCTAssertFalse(failed)
        XCTAssertEqual(fail.targets.count, 3)
        XCTAssertEqual(sleeper.sleeps, [.milliseconds(500), .milliseconds(500)])
    }

    func testSetNewIPOverNETUsesAdminPort() async throws {
        let mock = MockTransport()
        let factory = RecordingFactory(mock: mock)
        let link = POSLink(factory: factory.factory)
        try await LANTools.setNewIP(IPv4Octets(192, 168, 1, 99), port: .net, printerIP: IPv4Octets(192, 168, 1, 50),
                                    localAddresses: ["192.168.1.10"], link: link)
        XCTAssertEqual(factory.targets, [.net(host: "192.168.1.50", port: 4000, connectTimeout: .seconds(1))])
        let writes = await mock.writes
        XCTAssertEqual(writes, [POSCommand.setIP(IPv4Octets(192, 168, 1, 99))])
    }

    func testSetNewIPReportsSubnetMismatch() async throws {
        let factory = RecordingFactory(mock: MockTransport())
        let link = POSLink(factory: factory.factory)
        do {
            try await LANTools.setNewIP(IPv4Octets(10, 0, 0, 2), port: .net, printerIP: IPv4Octets(192, 168, 123, 100),
                                        localAddresses: ["10.0.0.7"], link: link)
            XCTFail("expected mismatch")
        } catch {
            XCTAssertEqual(error as? POSError, .subnetMismatch(local: "10.0.0.7", printer: "192.168.123.100"))
        }
        XCTAssertTrue(factory.targets.isEmpty)
        try await LANTools.setNewIP(IPv4Octets(10, 0, 0, 2), port: .net, printerIP: IPv4Octets(192, 168, 123, 100),
                                    localAddresses: ["10.0.0.7"], ignoreSubnet: true, link: link)
        XCTAssertEqual(factory.targets.count, 1)
    }

    func testSetNewIPAndNewIDOverPort() async throws {
        let mock = MockTransport()
        let factory = RecordingFactory(mock: mock)
        let link = POSLink(factory: factory.factory)
        await link.setTarget(.usb(locationID: nil, interfaceNumber: nil))
        try await LANTools.setNewIP(IPv4Octets(1, 2, 3, 4), port: .usb, printerIP: IPv4Octets(9, 9, 9, 9), localAddresses: [],
                                    link: link)
        try await LANTools.newID(IPv4Octets(5, 6, 7, 8), port: .usb, printerIP: IPv4Octets(9, 9, 9, 9), link: link)
        let writes = await mock.writes
        XCTAssertEqual(writes, [POSCommand.setIPOverPort(IPv4Octets(1, 2, 3, 4)), POSCommand.newIDOverPort(IPv4Octets(5, 6, 7, 8))])
        XCTAssertEqual(factory.targets, [.usb(locationID: nil, interfaceNumber: nil)])
        await link.close()
    }

    func testNewIDOverNET() async throws {
        let mock = MockTransport()
        let factory = RecordingFactory(mock: mock)
        try await LANTools.newID(IPv4Octets(0, 0, 0, 7), port: .net, printerIP: IPv4Octets(10, 1, 1, 1),
                                 link: POSLink(factory: factory.factory))
        XCTAssertEqual(factory.targets, [.net(host: "10.1.1.1", port: 4000, connectTimeout: .seconds(1))])
        let writes = await mock.writes
        XCTAssertEqual(writes, [Data([0x1F, 0x1B, 0x1F, 0x33, 0, 0, 0, 7, 0])])
    }

    func testPingLoop() async {
        let results = Collector<LANTools.PingResult>()
        let calls = Collector<String>()
        let sleeper = FakeSleeper()
        await LANTools.ping("10.0.0.5", count: 3, pinger: { host in
            calls.append(host)
            if calls.items.count == 2 { throw TransportError.timeout(operation: .discover, expected: 1, count: 0, transferred: Data()) }
            return .milliseconds(4)
        }, sleeper: sleeper) { results.append($0) }
        XCTAssertEqual(results.items, [.init(sequence: 1, roundTrip: .milliseconds(4)), .init(sequence: 2, roundTrip: nil),
                                       .init(sequence: 3, roundTrip: .milliseconds(4))])
        XCTAssertEqual(sleeper.sleeps, [.seconds(1), .seconds(1)])
        XCTAssertTrue(LANTools.sharesSubnet(printer: IPv4Octets(10, 0, 7, 222), localAddresses: ["x", "10.0.7.5"]))
    }

    func testPingLoopbackWithICMP() async throws {
        // Unprivileged ICMP to loopback only; skipped where the sandbox forbids it.
        do {
            let rtt = try await ICMPPing.ping("127.0.0.1", timeout: .seconds(1))
            XCTAssertLessThan(rtt, .seconds(1))
        } catch {
            throw XCTSkip("ICMP datagram sockets unavailable: \(error)")
        }
    }
}
