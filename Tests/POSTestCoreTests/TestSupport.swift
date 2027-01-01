import Foundation
import PrinterKit
@testable import POSTestCore

/// Records every target requested from the factory and hands out transports.
final class RecordingFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var _targets: [POSTarget] = []
    private let make: @Sendable (POSTarget, Int) -> any PrinterTransport

    init(make: @escaping @Sendable (POSTarget, Int) -> any PrinterTransport) { self.make = make }

    /// Every call returns the same mock.
    convenience init(mock: MockTransport) { self.init { _, _ in mock } }

    var targets: [POSTarget] { lock.lock(); defer { lock.unlock() }; return _targets }

    var factory: POSTransportFactory {
        { [self] target in
            lock.lock()
            _targets.append(target)
            let index = _targets.count
            lock.unlock()
            return make(target, index)
        }
    }
}

/// A transport whose open always fails.
actor FailingTransport: PrinterTransport {
    nonisolated let endpoint = TransportEndpoint(kind: .mock, id: "fail", displayName: "Fail")
    var isOpen: Bool { false }
    func open() async throws { throw TransportError.network("refused") }
    func close() async {}
    func write(_ data: Data, options: WriteOptions) async throws { throw TransportError.notOpen }
    func read(exactly count: Int, timeout: Duration) async throws -> Data { throw TransportError.notOpen }
    func read(upTo maxCount: Int, timeout: Duration, interByteGap: Duration) async throws -> Data { throw TransportError.notOpen }
    func discardInput() async throws {}
    func exchange(_ request: Data, responseLength: Int, timeout: Duration) async throws -> Data { throw TransportError.notOpen }
    func setTrafficLog(_ log: TrafficLog?) {}
}

/// Fake clock: records requested sleeps, returns immediately and cancels after a budget.
final class FakeSleeper: POSSleeper, @unchecked Sendable {
    private let lock = NSLock()
    private var _sleeps: [Duration] = []
    private let budget: Int

    init(budget: Int = .max) { self.budget = budget }

    var sleeps: [Duration] { lock.lock(); defer { lock.unlock() }; return _sleeps }

    func sleep(for duration: Duration) async throws {
        let exhausted = lock.withLock {
            _sleeps.append(duration)
            return _sleeps.count > budget
        }
        if exhausted { throw CancellationError() }
        await Task.yield()
    }
}

/// Thread-safe collector for async callbacks.
final class Collector<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [T] = []
    func append(_ item: T) { lock.lock(); _items.append(item); lock.unlock() }
    var items: [T] { lock.lock(); defer { lock.unlock() }; return _items }
}

/// Loopback UDP responder: replies to every datagram with the given packets.
final class UDPResponder: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let received = Collector<Data>()

    init(replies: [Data]) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        self.fd = fd
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr -> Bool in
                bind(fd, addr, length) == 0 && getsockname(fd, addr, &length) == 0
            }
        }
        guard fd >= 0, bound else { throw TransportError.network("bind") }
        port = UInt16(bigEndian: address.sin_port)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let received = self.received
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 2048)
            var source = sockaddr_in()
            var sourceLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &sourceLength) }
            }
            guard n > 0 else { return }
            received.append(Data(buffer.prefix(n)))
            for reply in replies {
                _ = reply.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &source) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            sendto(fd, bytes.baseAddress, bytes.count, 0, $0, sourceLength)
                        }
                    }
                }
            }
        }
    }

    var requests: [Data] { received.items }

    deinit { close(fd) }
}

/// A 34-byte FOUND reply.
func foundReply(mac: [UInt8], ip: [UInt8], dhcp: Bool = false, prefix: String = "XP0001FOUND") -> Data {
    var out = Data(prefix.utf8)
    out.append(contentsOf: mac)
    out.append(contentsOf: [0xAA, 0xBB])
    out.append(contentsOf: ip)
    out.append(contentsOf: [255, 255, 255, 0])
    out.append(contentsOf: Array(ip.prefix(3)) + [1])
    out.append(contentsOf: [0x8C, 0x23, dhcp ? 1 : 0])
    return out
}

extension POSLink {
    /// Send to `target` with a request the test always admits.
    @discardableResult
    func send(_ steps: [POSStep], to target: POSTarget) async throws -> Int {
        try await send(steps, to: POSRequest(target: target, admit: {}))
    }

    /// Several writes without pauses to `target`, always admitted.
    @discardableResult
    func send(_ writes: [Data], to target: POSTarget) async throws -> Int { try await send(writes.steps, to: target) }

    /// One write to `target`, always admitted.
    @discardableResult
    func send(_ data: Data, to target: POSTarget) async throws -> Int { try await send([POSStep(data)], to: target) }
}
