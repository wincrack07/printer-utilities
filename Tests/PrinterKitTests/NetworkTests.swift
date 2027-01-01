import XCTest
import PrinterKit

final class NetworkTests: XCTestCase {
    /// Bind only to loopback, letting Darwin allocate a port for the test.
    private func listener(_ type: Int32) throws -> (Int32, UInt16) {
        let fd = socket(AF_INET, type, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(addr.sin_len)
        try withUnsafeMutablePointer(to: &addr) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                guard Darwin.bind(fd, p, len) == 0, getsockname(fd, p, &len) == 0 else {
                    Darwin.close(fd)
                    throw TransportError.network("loopback bind")
                }
            }
        }
        return (fd, UInt16(bigEndian: addr.sin_port))
    }

    func testTCPDelayedReply() async throws {
        let (fd, port) = try listener(SOCK_STREAM)
        defer { Darwin.close(fd) }
        XCTAssertEqual(listen(fd, 1), 0)
        let t = TCPTransport(host: "127.0.0.1", port: port)
        try await t.open()
        let peer = accept(fd, nil, nil)
        defer { Darwin.close(peer) }
        XCTAssertGreaterThanOrEqual(peer, 0)
        try await t.write(Data([1,2,3]))
        var bytes = [UInt8](repeating: 0, count: 3)
        XCTAssertEqual(recv(peer, &bytes, 3, MSG_WAITALL), 3)
        XCTAssertEqual(bytes, [1,2,3])
        let empty = try await t.read(upTo: 5, timeout: .milliseconds(15))
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(send(peer, &bytes, 3, 0), 3)
        let first = try await t.read(exactly: 1, timeout: .seconds(1))
        let last = try await t.read(exactly: 2, timeout: .seconds(1))
        XCTAssertEqual(first + last, Data(bytes))
        await t.close()
    }

    func testUDP() async throws {
        let loop = try XCTUnwrap(IPv4Interface.local().first { $0.address == "127.0.0.1" })
        let (fd, port) = try listener(SOCK_DGRAM)
        defer { Darwin.close(fd) }
        let echo = Task.detached {
            var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&item, 1, 1000) == 1 else { return }
            var addr = sockaddr()
            var length = socklen_t(MemoryLayout<sockaddr>.size)
            var data = [UInt8](repeating: 0, count: 16)
            let n = recvfrom(fd, &data, 16, 0, &addr, &length)
            if n > 0 { _ = sendto(fd, &data, n, 0, &addr, length) }
        }
        let result = try await UDPBroadcast.send(Data([22,33]), to: loop.address, port: port,
                                                 interface: loop, window: .milliseconds(200))
        await echo.value
        XCTAssertEqual(result.first?.data, Data([22,33]))
        XCTAssertEqual(result.first?.port, port)
    }

    /// Hosted CI runners (GitHub Actions sets `CI`) may lack services a Mac normally has.
    /// There a failure to reach them skips the test; everywhere else it still fails.
    private var onCI: Bool { ProcessInfo.processInfo.environment["CI"] != nil }

    func testPingLoopback() async throws {
        do {
            let rtt = try await ICMPPing.ping("127.0.0.1")
            XCTAssertGreaterThanOrEqual(rtt, .zero)
        } catch let error where onCI {
            throw XCTSkip("Unprivileged ICMP to loopback unavailable on this CI runner: \(error)")
        }
    }

    func testQueues() async throws {
        do {
            let queues = try await SpoolerPrinting.queues()
            XCTAssertTrue(queues.allSatisfy { !$0.isEmpty })
        } catch let error where onCI {
            throw XCTSkip("CUPS scheduler unavailable on this CI runner: \(error)")
        }
    }
}
