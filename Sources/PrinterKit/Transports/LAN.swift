import Foundation

/// A local IPv4 interface, including virtual and loopback addresses.
public struct IPv4Interface: Hashable, Identifiable, Sendable {
    /// BSD name, e.g. en0.
    public let name: String
    /// Numeric local address.
    public let address: String
    /// Subnet mask.
    public let mask: String
    /// Directed broadcast address, nil on interfaces without broadcast support.
    public let broadcast: String?
    /// Unique name and address for interface selection.
    public var id: String { name + "/" + address }

    /// An interface record (tests and previews).
    public init(name: String, address: String, mask: String, broadcast: String?) {
        self.name = name
        self.address = address
        self.mask = mask
        self.broadcast = broadcast
    }

    /// List active IPv4 addresses without contacting any hosts.
    public static func local() throws -> [IPv4Interface] {
        var start: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&start) == 0 else { throw TransportError.posix("getifaddrs") }
        defer { freeifaddrs(start) }
        var result: [IPv4Interface] = []
        var cursor = start
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET,
                  item.ifa_flags & UInt32(IFF_UP) != 0, let mask = item.ifa_netmask else { continue }
            let local = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            let netmask = UnsafeRawPointer(mask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            let dest = in_addr(s_addr: local.s_addr | ~netmask.s_addr)
            result.append(IPv4Interface(name: String(cString: item.ifa_name), address: dotted(local), mask: dotted(netmask),
                                        broadcast: item.ifa_flags & UInt32(IFF_BROADCAST) == 0 ? nil : dotted(dest)))
        }
        return result.sorted { $0.id < $1.id }
    }
}

private func dotted(_ address: in_addr) -> String {
    var value = address
    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    inet_ntop(AF_INET, &value, &buffer, socklen_t(buffer.count))
    return String(cString: buffer)
}

/// IPv4 datagrams in arrival order. No protocol-specific interpretation or retries.
public enum UDPBroadcast {
    /// A datagram and the address of its sender.
    public struct Reply: Sendable, Equatable {
        /// Source IPv4 address.
        public let address: String
        /// Source UDP port.
        public let port: UInt16
        /// Entire datagram.
        public let data: Data
    }

    /// Send once and collect replies. Nil destination uses the selected interface's
    /// broadcast or 255.255.255.255. Local port zero asks the OS for an ephemeral port.
    public static func send(_ data: Data, to address: String? = nil, port: UInt16, interface: IPv4Interface? = nil,
                            localPort: UInt16 = 0, window: Duration = .seconds(1)) async throws -> [Reply] {
        guard port > 0, data.count <= 65507, window >= .zero else { throw TransportError.invalidParameter("UDP") }
        return try await ChannelRunner(label: "PrinterKit.UDP").runDetached { flag in
            let target = address ?? interface?.broadcast ?? "255.255.255.255"
            let socket = try Datagram(proto: IPPROTO_UDP, interface: interface, localPort: localPort)
            try socket.send(data, target, port)
            var replies: [Reply] = []
            let end = Deadline(window.timeInterval)
            while let received = try socket.next(end, flag) { replies.append(received) }
            return replies
        }
    }
}

/// Unprivileged ICMP echo over a Darwin datagram socket.
public enum ICMPPing {
    /// Send one echo to a numeric IPv4 address and return round-trip time.
    public static func ping(_ address: String, interface: IPv4Interface? = nil,
                            timeout: Duration = .seconds(1)) async throws -> Duration {
        try await ChannelRunner(label: "PrinterKit.ICMP").runDetached { flag in
            let socket = try Datagram(proto: IPPROTO_ICMP, interface: interface, localPort: 0)
            var packet = Data([8, 0, 0, 0])
            packet += Data((0..<12).map { _ in UInt8.random(in: 0...255) })
            var sum = 0
            for i in stride(from: 0, to: packet.count, by: 2) { sum += Int(packet.uint16BE(at: i)!) }
            while sum > 65535 { sum = (sum & 65535) + (sum >> 16) }
            packet[2] = ~UInt8(sum >> 8)
            packet[3] = ~UInt8(truncatingIfNeeded: sum)
            let start = ContinuousClock.now
            let end = Deadline(timeout.timeInterval)
            try socket.send(packet, address, 0)
            while let reply = try socket.next(end, flag) {
                let d = reply.data
                guard reply.address == address, let first = d.first else { continue }
                let offset = first >> 4 == 4 ? Int(first & 15) * 4 : 0
                guard d.count >= offset + packet.count, d[offset] == 0, d[offset + 1] == 0,
                      d[(offset+6)..<(offset+packet.count)].elementsEqual(packet.dropFirst(6)) else { continue }
                return start.duration(to: .now)
            }
            throw TransportError.timeout(operation: .discover, expected: 1, count: 0, transferred: Data())
        }
    }
}

/// Non-blocking IPv4 datagram socket shared by UDP discovery and ICMP echo.
final class Datagram {
    private let fd: Int32
    private var buffer = [UInt8](repeating: 0, count: 65536)

    /// Local address to bind, or nil to let the first send pick an ephemeral port.
    /// Always the wildcard address: on Darwin a socket bound to a unicast address
    /// does not receive datagrams sent to 255.255.255.255 or a directed broadcast.
    /// The interface is pinned with IP_BOUND_IF instead.
    static func bindAddress(interface: IPv4Interface?, localPort: UInt16) -> (host: String, port: UInt16)? {
        interface != nil || localPort != 0 ? ("0.0.0.0", localPort) : nil
    }

    init(proto: Int32, interface: IPv4Interface?, localPort: UInt16) throws {
        fd = socket(AF_INET, SOCK_DGRAM, proto)
        guard fd >= 0 else { throw TransportError.posix("socket") }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw TransportError.posix("fcntl") }
        var yes: Int32 = 1
        if proto == IPPROTO_UDP && setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, 4) != 0 {
            throw TransportError.posix("SO_BROADCAST")
        }
        if proto == IPPROTO_UDP && localPort != 0 {
            // A fixed port such as 9000 may also be held by another discovery socket.
            guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, 4) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, 4) == 0 else {
                throw TransportError.posix("SO_REUSEPORT")
            }
        }
        if let interface {
            var index = if_nametoindex(interface.name)
            guard index > 0, setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, 4) == 0 else {
                throw TransportError.posix("IP_BOUND_IF")
            }
        }
        if let local = Self.bindAddress(interface: interface, localPort: localPort) {
            try withAddress(local.host, local.port) { address, len in
                guard bind(fd, address, len) == 0 else { throw TransportError.posix("bind") }
            }
        }
    }

    /// Address and port the socket is bound to, as reported by the kernel.
    var localAddress: (host: String, port: UInt16)? {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) == 0 }
        }
        return ok ? (dotted(address.sin_addr), UInt16(bigEndian: address.sin_port)) : nil
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    private func withAddress(_ host: String, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> Void) throws {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard !host.utf8.contains(0), inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
            throw TransportError.invalidParameter(host)
        }
        try withUnsafePointer(to: &address) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    func send(_ data: Data, _ address: String, _ port: UInt16) throws {
        try withAddress(address, port) { target, len in
            let n = data.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, target, len) }
            guard n == data.count else { throw TransportError.posix("sendto") }
        }
    }

    func next(_ deadline: Deadline, _ flag: CancellationFlag) throws -> UDPBroadcast.Reply? {
        while deadline.remaining > 0 {
            try flag.check()
            guard try waitForFD(fd, events: POLLIN, timeout: min(ioSlice, deadline.remaining)) else { continue }
            var source = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                    buffer.withUnsafeMutableBytes { recvfrom(fd, $0.baseAddress, $0.count, 0, addr, &length) }
                }
            }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            if n < 0 { throw TransportError.posix("recvfrom") }
            return UDPBroadcast.Reply(address: dotted(source.sin_addr), port: UInt16(bigEndian: source.sin_port),
                                      data: Data(buffer.prefix(n)))
        }
        return nil
    }
}
