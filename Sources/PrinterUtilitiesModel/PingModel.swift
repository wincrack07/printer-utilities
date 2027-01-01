import POSTestCore
import SwiftUI

/// The Ping sheet's echo loop (`ctl 1018`).
@MainActor public final class PingModel: ObservableObject {
    @Published public private(set) var lines: [String] = []
    @Published public private(set) var running = false
    private var task: Task<Void, Never>?
    private let pinger: LANTools.Pinger

    public init(pinger: @escaping LANTools.Pinger = LANTools.icmpPinger) {
        self.pinger = pinger
    }

    public func start(host: String) {
        guard !running else { return }
        // The validated address in its canonical form, never the text as typed.
        guard let host = IPv4Octets(host)?.description else {
            lines.append(POSAppModel.message(for: POSError.invalidAddress(host)))
            return
        }
        running = true
        let pinger = self.pinger
        task = Task { [weak self] in
            await LANTools.ping(host, pinger: pinger) { result in
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    if let rtt = result.roundTrip {
                        let ms = Double(rtt.components.attoseconds) / 1e15 + Double(rtt.components.seconds) * 1000
                        self.lines.append(String(format: L("Reply from %@: seq=%lld time=%.1f ms"), host, Int64(result.sequence), ms))
                    } else {
                        self.lines.append(String(format: L("Request timed out: seq=%lld"), Int64(result.sequence)))
                    }
                }
            }
        }
    }

    /// Empty the list, for a newly opened sheet.
    public func clear() { lines = [] }

    public func stop() {
        task?.cancel()
        task = nil
        running = false
    }
}
