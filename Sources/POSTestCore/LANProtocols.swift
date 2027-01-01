import Foundation
import PrinterKit

/// Sleeps between scheduled actions. Tests inject a fake clock.
public protocol POSSleeper: Sendable {
    /// Suspend for `duration` or throw when cancelled.
    func sleep(for duration: Duration) async throws
}

/// Real time.
public struct SystemSleeper: POSSleeper {
    /// The shared clock.
    public init() {}
    /// `Task.sleep`.
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

// MARK: - Auto Set IP (dialog 204, §3.12)

/// A printer found by the Auto Set IP search.
public struct AutoIPDevice: Equatable, Sendable, Identifiable {
    /// Six MAC bytes.
    public var mac: [UInt8]
    /// Reply bytes 17…18, meaning unknown.
    public var reserved: [UInt8]
    /// Printer IP address.
    public var ip: IPv4Octets
    /// Subnet mask.
    public var mask: IPv4Octets
    /// Gateway.
    public var gateway: IPv4Octets
    /// Raw port (little-endian in the reply).
    public var port: UInt16
    /// DHCP flag.
    public var dhcp: Bool

    /// Unique MAC text.
    public var id: String { macText }
    /// MAC as `%02X-%02X-%02X-%02X-%02X-%02X`.
    public var macText: String { mac.map { String(format: "%02X", $0) }.joined(separator: "-") }

    /// A device record.
    public init(mac: [UInt8], reserved: [UInt8] = [0, 0], ip: IPv4Octets, mask: IPv4Octets, gateway: IPv4Octets,
                port: UInt16, dhcp: Bool) {
        self.mac = mac
        self.reserved = reserved
        self.ip = ip
        self.mask = mask
        self.gateway = gateway
        self.port = port
        self.dhcp = dhcp
    }
}

/// Sends one datagram and returns the datagrams received during `window`.
public typealias DatagramExchange = @Sendable (_ payload: Data, _ host: String, _ port: UInt16,
                                               _ localPort: UInt16, _ window: Duration) async throws -> [Data]

/// UDP discovery and configuration on port 9000.
public enum AutoIP {
    /// UDP port of the protocol.
    public static let port: UInt16 = 9000
    /// Search payload `XP0001FIND`.
    public static let findPacket = Data("XP0001FIND".utf8)

    /// PrinterKit's UDP helper.
    public static func udpExchange(interface: IPv4Interface?) -> DatagramExchange {
        { payload, host, port, localPort, window in
            try await UDPBroadcast.send(payload, to: host, port: port, interface: interface, localPort: localPort,
                                        window: window).map(\.data)
        }
    }

    /// Parse a 34-byte `XP0001FOUND` reply (prefix compared case-insensitively).
    public static func parseReply(_ data: Data) -> AutoIPDevice? {
        let d = Data(data)
        guard d.count == 34, String(decoding: d.prefix(11), as: UTF8.self).uppercased() == "XP0001FOUND",
              let ip = IPv4Octets(bytes: d.subdata(in: 19..<23)),
              let mask = IPv4Octets(bytes: d.subdata(in: 23..<27)),
              let gateway = IPv4Octets(bytes: d.subdata(in: 27..<31)) else { return nil }
        return AutoIPDevice(mac: Array(d[11..<17]), reserved: Array(d[17..<19]), ip: ip, mask: mask, gateway: gateway,
                            port: UInt16(d[31]) | UInt16(d[32]) << 8, dhcp: d[33] != 0)
    }

    /// Unique devices of the replies in arrival order (deduplicated by MAC).
    public static func devices(from replies: [Data]) -> [AutoIPDevice] {
        var seen = Set<[UInt8]>()
        return replies.compactMap(parseReply).filter { seen.insert($0.mac).inserted }
    }

    /// Search (`ctl 1248`). The original listened forever; this listens for `window`.
    public static func search(exchange: DatagramExchange, host: String = "255.255.255.255", port: UInt16 = AutoIP.port,
                              localPort: UInt16 = AutoIP.port, window: Duration = .seconds(3)) async throws -> [AutoIPDevice] {
        devices(from: try await exchange(findPacket, host, port, localPort, window))
    }

    /// Save (`ctl 1250`): 33 bytes. Bytes 16…17 are `00 00` (uninitialised in the original);
    /// bytes 30…31 are always 9100 (`8C 23`), as in the original.
    public static func savePacket(mac: [UInt8], ip: IPv4Octets, mask: IPv4Octets, gateway: IPv4Octets, dhcp: Bool) -> Data {
        precondition(mac.count == 6, "MAC must have six bytes")
        return Data("XP0001SAVE".utf8) + Data(mac) + Data([0x00, 0x00]) + ip.data + mask.data + gateway.data
            + Data([0x8C, 0x23, dhcp ? 1 : 0])
    }

    /// Send the Save packet once.
    public static func save(_ packet: Data, exchange: DatagramExchange, host: String = "255.255.255.255",
                            port: UInt16 = AutoIP.port, localPort: UInt16 = AutoIP.port) async throws {
        _ = try await exchange(packet, host, port, localPort, .zero)
    }

    /// Hidden Test Print (`ctl 1251`): text sent to IP:9100.
    public static func testPrintText(chinese: Bool) -> Data {
        chinese ? ((try? PrinterTextEncoding.gbk.encode("欢迎使用自动IP设置\n")) ?? Data())
                : Data("Welcome use Auto Set IP\n".utf8)
    }
}

// MARK: - Net Monitor (dialog 191, §3.11)

/// LED colours of the Net Monitor.
public enum MonitorLED: Int, Sendable, Equatable {
    /// Error or attention (Red.bmp).
    case red = 0
    /// Normal (Green.bmp).
    case green = 1
    /// Not monitoring (Black.bmp).
    case black = 2
}

/// The ten status lamps, index 0…9 as in the original.
public enum MonitorLamp: Int, CaseIterable, Sendable {
    case autoRecoverableError, unrecoverableError, busy, paperNearEnd, drawerOpen, feedButton, cutter, coverOpen,
         paperOut, online

    /// Original Chinese caption.
    public var chineseTitle: String {
        ["自动恢复错误", "不可恢复错误", "打印机忙", "纸将尽", "钱箱开", "按键走纸", "切纸", "面盖开", "缺纸", "打印机在线"][rawValue]
    }
}

/// Monitor events reported to the UI.
public enum NetMonitorEvent: Equatable, Sendable {
    /// LEDs changed.
    case leds([MonitorLED])
    /// The connection succeeded and polling started.
    case connected
    /// The connection failed or was lost; it will be retried.
    case disconnected
    /// The monitor stopped.
    case stopped
}

/// Polls `1B 76 00` on port 4000 and decodes the four-byte ASB reply.
public enum NetMonitor {
    /// Admin and status port.
    public static let port: UInt16 = 4000
    /// Poll request.
    public static let poll = Data([0x1B, 0x76, 0x00])

    /// LED colours for a reply. Nil when fewer than four bytes arrived.
    public static func leds(for reply: Data) -> [MonitorLED]? {
        guard reply.count >= 4 else { return nil }
        let b = Array(reply.prefix(4))
        let s = UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
        var leds = [MonitorLED](repeating: .green, count: 10)
        leds[4] = .red
        if s & 0x0000_0C00 != 0 { leds[8] = .red }
        if s & 0x0040_0000 != 0 { leds[0] = .red }
        if s & 0x0020_0000 != 0 { leds[1] = .red }
        if s & 0x4000_0000 != 0 { leds[5] = .red }
        if s & 0x2000_0000 != 0 { leds[7] = .red }
        if s & 0x0400_0000 != 0 { leds[4] = .green }
        if s & 0x0800_0000 != 0 { leds[9] = .red }
        return leds
    }

    /// All lamps black (stopped or not connected).
    public static let allBlack = [MonitorLED](repeating: .black, count: 10)
    /// All lamps green (just connected).
    public static let allGreen = [MonitorLED](repeating: .green, count: 10)
    /// After five empty reads: lamps 0…8 black and "online" red.
    public static let lost: [MonitorLED] = [MonitorLED](repeating: .black, count: 9) + [.red]

    /// Run until the task is cancelled. Reconnects every second after a failure and after
    /// five consecutive empty or failed reads.
    public static func run(host: String, connectTimeout: Duration = .seconds(1), readTimeout: Duration = .milliseconds(300),
                           factory: POSTransportFactory = POSLink.systemFactory,
                           sleeper: any POSSleeper = SystemSleeper(), log: TrafficLog? = nil,
                           events: @escaping @Sendable (NetMonitorEvent) async -> Void) async {
        let target = POSTarget.net(host: host, port: port, connectTimeout: connectTimeout)
        var stopped = false
        while !stopped && !Task.isCancelled {
            let link = factory(target)
            if let log { await link.setTrafficLog(log) }
            do { try await link.open() } catch {
                await events(.leds(allBlack))
                await events(.disconnected)
                do { try await sleeper.sleep(for: .seconds(1)) } catch { stopped = true }
                continue
            }
            await events(.leds(allGreen))
            await events(.connected)
            var failures = 0
            while !stopped && !Task.isCancelled {
                var reply = Data()
                do { try await link.write(poll) } catch { reply = Data() }
                do { try await sleeper.sleep(for: .milliseconds(100)) } catch {
                    stopped = true
                    break
                }
                do { reply = try await link.read(upTo: 20, timeout: readTimeout) } catch { reply = Data() }
                if Task.isCancelled { break }
                if let leds = leds(for: reply) {
                    failures = 0
                    await events(.leds(leds))
                } else {
                    failures += 1
                    if failures >= 5 {
                        await events(.leds(lost))
                        await events(.disconnected)
                        break
                    }
                }
            }
            await link.close()
        }
        await events(.leds(allBlack))
        await events(.stopped)
    }
}

// MARK: - Main window network tools (§2.3)

/// Connect, Ping, Refresh, Set New IP and New ID.
public enum LANTools {
    /// Raw print port.
    public static let printPort: UInt16 = 9100

    /// Non-loopback local IPv4 addresses (Refresh, `ctl 1014`).
    public static func localAddresses() -> [IPv4Interface] {
        ((try? IPv4Interface.local()) ?? []).filter { !$0.address.hasPrefix("127.") }
    }

    /// Connect test (`ctl 1015`): up to `attempts` TCP connects 500 ms apart; no data is sent.
    public static func connectTest(host: String, port: UInt16 = LANTools.printPort, timeout: Duration = .seconds(1),
                                   attempts: Int = 3, factory: POSTransportFactory = POSLink.systemFactory,
                                   sleeper: any POSSleeper = SystemSleeper()) async -> Bool {
        for attempt in 1...max(1, attempts) {
            let link = factory(.net(host: host, port: port, connectTimeout: timeout))
            do {
                try await link.open()
                await link.close()
                return true
            } catch {
                await link.close()
                if attempt < attempts { try? await sleeper.sleep(for: .milliseconds(500)) }
            }
        }
        return false
    }

    /// Whether any local address shares the printer's first three octets.
    public static func sharesSubnet(printer: IPv4Octets, localAddresses: [String]) -> Bool {
        localAddresses.compactMap(IPv4Octets.init).contains { $0.sharesSubnet24(with: printer) }
    }

    /// Set New IP (`ctl 1016`). Over COM/USB the command goes to the current port, or to
    /// `portRequest`'s destination when given. Over NET it goes to PrinterIP:4000 through the
    /// link's queue; when no local address is on the printer's /24 subnet this throws
    /// ``POSError/subnetMismatch(local:printer:)`` unless `ignoreSubnet` is set. The original
    /// temporarily re-addressed the PC network card instead; that is not reproduced.
    public static func setNewIP(_ newIP: IPv4Octets, port: POSPort, printerIP: IPv4Octets, localAddresses: [String],
                                ignoreSubnet: Bool = false, link: POSLink, portRequest: POSRequest? = nil,
                                connectTimeout: Duration = .seconds(1)) async throws {
        if port != .net {
            try await send(POSCommand.setIPOverPort(newIP), link: link, request: portRequest)
            return
        }
        if !ignoreSubnet, !sharesSubnet(printer: printerIP, localAddresses: localAddresses) {
            throw POSError.subnetMismatch(local: localAddresses.first ?? "", printer: printerIP.description)
        }
        try await link.sendOnce(POSCommand.setIP(newIP),
                                to: .net(host: printerIP.description, port: NetMonitor.port, connectTimeout: connectTimeout))
    }

    /// New ID (`ctl 1017`): NET → PrinterIP:4000 through the link's queue; COM/USB → the bytes
    /// the original built before aborting, to the current port or `portRequest`'s destination.
    public static func newID(_ id: IPv4Octets, port: POSPort, printerIP: IPv4Octets, link: POSLink,
                             portRequest: POSRequest? = nil, connectTimeout: Duration = .seconds(1)) async throws {
        if port != .net {
            try await send(POSCommand.newIDOverPort(id), link: link, request: portRequest)
            return
        }
        try await link.sendOnce(POSCommand.newIDOverAdmin(id),
                                to: .net(host: printerIP.description, port: NetMonitor.port, connectTimeout: connectTimeout))
    }

    private static func send(_ data: Data, link: POSLink, request: POSRequest?) async throws {
        if let request { try await link.send([POSStep(data)], to: request) } else { try await link.send(data) }
    }

    /// One ping result.
    public struct PingResult: Equatable, Sendable {
        /// Sequence number from 1.
        public let sequence: Int
        /// Round trip, nil on timeout or error.
        public let roundTrip: Duration?
    }

    /// Sends one echo.
    public typealias Pinger = @Sendable (String) async throws -> Duration

    /// PrinterKit's unprivileged ICMP echo with a one-second timeout.
    public static let icmpPinger: Pinger = { host in try await ICMPPing.ping(host, timeout: .seconds(1)) }

    /// Ping (`ctl 1018`, the original ran `ping -t`): echo every `interval` until cancelled
    /// or `count` results have been reported.
    public static func ping(_ host: String, count: Int? = nil, interval: Duration = .seconds(1), pinger: Pinger = LANTools.icmpPinger,
                            sleeper: any POSSleeper = SystemSleeper(),
                            onResult: @escaping @Sendable (PingResult) async -> Void) async {
        var sequence = 0
        while !Task.isCancelled {
            sequence += 1
            let rtt = try? await pinger(host)
            if Task.isCancelled { break }
            await onResult(PingResult(sequence: sequence, roundTrip: rtt))
            if let count, sequence >= count { break }
            do { try await sleeper.sleep(for: interval) } catch { break }
        }
    }
}
