import Foundation
import Network

/// Network.framework TCP stream. The default raw printer port is 9100.
public actor TCPTransport: ChannelBackedTransport {
    /// Host and port in display form.
    public nonisolated let endpoint: TransportEndpoint
    private let host: String
    private let port: UInt16
    private let connectTimeout: Duration
    let runner = ChannelRunner(label: "PrinterKit.TCP")
    var log: TrafficLog?

    /// Accept a hostname or numeric address. Port zero is rejected on open.
    public init(host: String, port: UInt16 = 9100, connectTimeout: Duration = .seconds(3)) {
        self.host = host
        self.port = port
        self.connectTimeout = connectTimeout
        let label = "\(host):\(port)"
        endpoint = TransportEndpoint(kind: .tcp, id: label, displayName: label)
    }

    /// Wait for TCP readiness, including name resolution, within the configured deadline.
    public func open() async throws {
        let host = self.host, port = self.port, timeout = connectTimeout
        try await runner.open { flag in
            guard !host.isEmpty, let port = NWEndpoint.Port(rawValue: port), port.rawValue > 0 else {
                throw TransportError.invalidParameter(host)
            }
            return try TCPChannel(host, port, timeout, flag)
        }
    }

    /// Connect, then close without sending application bytes.
    public static func testConnection(host: String, port: UInt16 = 9100, timeout: Duration = .seconds(3)) async throws {
        let transport = TCPTransport(host: host, port: port, connectTimeout: timeout)
        try await transport.open()
        await transport.close()
    }
}

private final class TCPChannel: ByteChannel {
    let connection: NWConnection
    private let callbacks = DispatchQueue(label: "PrinterKit.TCP.callbacks")
    private typealias Receive = (Data?, Bool, NWError?)
    private var outstanding: IOCompletion<Receive>?
    private var pending = Data()
    private var terminal: TransportError?
    var usable: Bool { terminal == nil || !pending.isEmpty }

    init(_ host: String, _ port: NWEndpoint.Port, _ timeout: Duration, _ flag: CancellationFlag) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: tcp))
        let ready = IOCompletion<Result<Void, TransportError>>()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.finish(.success(()))
            case .failed(let error): ready.finish(.failure(.network(error.localizedDescription)))
            case .cancelled: ready.finish(.failure(.cancelled))
            default: return
            }
        }
        connection.start(queue: callbacks)
        do {
            try ready.wait(Deadline(timeout.timeInterval), flag,
                           .timeout(operation: .connect, expected: 0, count: 0, transferred: Data())).get()
        } catch {
            connection.cancel()
            throw error
        }
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        if let terminal { throw terminal }
        let data = Data(buffer.prefix(65536))
        let completion = IOCompletion<NWError?>()
        connection.send(content: data, completion: .contentProcessed { completion.finish($0) })
        do {
            if let error = try completion.wait(Deadline(timeout), flag,
                .timeout(operation: .write, expected: data.count, count: 0, transferred: Data())) {
                throw TransportError.network(error.localizedDescription)
            }
        } catch {
            // A timed-out send may still be in flight. Never enqueue the same bytes twice.
            terminal = .disconnected
            connection.cancel()
            throw error
        }
        return data.count
    }

    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int {
        if pending.isEmpty {
            if let terminal { throw terminal }
            let request: IOCompletion<Receive>
            if let outstanding { request = outstanding }
            else {
                request = IOCompletion()
                outstanding = request
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, end, error in
                    request.finish((data, end, error))
                }
            }
            // A deadline does not cancel NWConnection.receive. Reuse that request
            // on the next slice, so a late response is neither stolen nor lost.
            guard let (bytes, end, error) = request.poll(timeout) else { return 0 }
            outstanding = nil
            pending = bytes ?? Data()
            if end || error != nil { terminal = .disconnected }
            if pending.isEmpty, let terminal { throw terminal }
        }
        let n = min(buffer.count, pending.count)
        pending.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: n)
        pending.removeFirst(n)
        return n
    }

    func discardInput() throws {
        pending.removeAll()
        var scratch = [UInt8](repeating: 0, count: 65536)
        for _ in 0..<8 {
            if try scratch.withUnsafeMutableBytes({ try readSome(into: $0, timeout: 0.002) }) == 0 { break }
        }
    }

    func closeChannel() { connection.cancel() }
}
