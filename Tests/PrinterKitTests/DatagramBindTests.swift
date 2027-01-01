import XCTest
@testable import PrinterKit

/// Auto Set IP listens for replies to a broadcast search. Darwin delivers datagrams sent to
/// 255.255.255.255 or a directed broadcast only to sockets bound to the wildcard address, so
/// the socket must bind 0.0.0.0 and pin the interface with IP_BOUND_IF.
///
/// A hermetic broadcast round trip is not possible here: lo0 has no IFF_BROADCAST (sending
/// 255.255.255.255 pinned to lo0 fails with ENETUNREACH) and every other interface would put
/// the packet on the real network. These tests check the kernel-reported bind address instead.
final class DatagramBindTests: XCTestCase {
    private var loopback: IPv4Interface {
        get throws { try XCTUnwrap(IPv4Interface.local().first { $0.address == "127.0.0.1" }) }
    }

    func testBindAddressIsAlwaysWildcard() throws {
        let lan = IPv4Interface(name: "en0", address: "192.168.1.5", mask: "255.255.255.0", broadcast: "192.168.1.255")
        XCTAssertNil(Datagram.bindAddress(interface: nil, localPort: 0))
        XCTAssertEqual(Datagram.bindAddress(interface: nil, localPort: 9000)?.host, "0.0.0.0")
        XCTAssertEqual(Datagram.bindAddress(interface: lan, localPort: 9000)?.host, "0.0.0.0")
        XCTAssertEqual(Datagram.bindAddress(interface: lan, localPort: 9000)?.port, 9000)
        XCTAssertEqual(Datagram.bindAddress(interface: lan, localPort: 0)?.host, "0.0.0.0")
    }

    func testSocketWithInterfaceBindsWildcard() throws {
        let socket = try Datagram(proto: IPPROTO_UDP, interface: loopback, localPort: 0)
        let local = try XCTUnwrap(socket.localAddress)
        XCTAssertEqual(local.host, "0.0.0.0")
        XCTAssertGreaterThan(local.port, 0)
        // A broadcast-capable interface also binds the wildcard. Nothing is sent.
        if let lan = try IPv4Interface.local().first(where: { $0.broadcast != nil }) {
            let other = try Datagram(proto: IPPROTO_UDP, interface: lan, localPort: 0)
            XCTAssertEqual(other.localAddress?.host, "0.0.0.0")
        }
    }

    func testFixedPortCanBeShared() throws {
        let port = try XCTUnwrap(try Datagram(proto: IPPROTO_UDP, interface: loopback, localPort: 0).localAddress?.port)
        let a = try Datagram(proto: IPPROTO_UDP, interface: loopback, localPort: port)
        let b = try Datagram(proto: IPPROTO_UDP, interface: loopback, localPort: port)
        XCTAssertEqual(a.localAddress?.port, port)
        XCTAssertEqual(b.localAddress?.port, port)
    }

    /// The wildcard socket pinned to lo0 still receives a unicast reply on its fixed port.
    func testReplyToFixedPortOnPinnedInterface() async throws {
        let loop = try loopback
        // Borrow a free port, then release it for the exchange below.
        let localPort = try XCTUnwrap(try Datagram(proto: IPPROTO_UDP, interface: loop, localPort: 0).localAddress?.port)
        let peer = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        defer { Darwin.close(peer) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(addr.sin_len)
        let bound = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(peer, $0, len) == 0 && getsockname(peer, $0, &len) == 0 }
        }
        XCTAssertTrue(bound)
        let port = UInt16(bigEndian: addr.sin_port)
        let echo = Task.detached {
            var item = pollfd(fd: peer, events: Int16(POLLIN), revents: 0)
            guard poll(&item, 1, 1000) == 1 else { return UInt16(0) }
            var source = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            var data = [UInt8](repeating: 0, count: 16)
            let n = withUnsafeMutablePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(peer, &data, 16, 0, $0, &length) }
            }
            guard n > 0 else { return UInt16(0) }
            _ = withUnsafePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(peer, &data, n, 0, $0, length) }
            }
            return UInt16(bigEndian: source.sin_port)
        }
        let replies = try await UDPBroadcast.send(Data("XP0001FIND".utf8), to: "127.0.0.1", port: port,
                                                  interface: loop, localPort: localPort, window: .milliseconds(300))
        let sourcePort = await echo.value
        XCTAssertEqual(sourcePort, localPort)
        XCTAssertEqual(replies.map(\.data), [Data("XP0001FIND".utf8)])
    }
}
