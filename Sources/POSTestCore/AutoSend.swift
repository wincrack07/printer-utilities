import Foundation
import PrinterKit

/// AutoSend thread of the main window (§2.4): resend the payload every cycle until stopped.
public enum AutoSend {
    /// Allowed cycle in milliseconds.
    public static let cycleRange = 1...65535
    /// Default cycle (500 ms).
    public static let defaultCycle = 500

    /// Running totals: "The number of sent: %d,sended bytes:%d".
    public struct Progress: Equatable, Sendable {
        /// Completed sends.
        public var count = 0
        /// Bytes written.
        public var bytes = 0
        /// Zero totals.
        public init(count: Int = 0, bytes: Int = 0) {
            self.count = count
            self.bytes = bytes
        }
    }

    /// Run until the task is cancelled, a send fails or `limit` sends complete.
    /// The cycle sleep follows each send. Returns the totals and the error that stopped it, if any.
    /// A send that fails after the task was cancelled still returns its error (a frame that was
    /// being finished); only the cancellation itself returns none.
    @discardableResult
    public static func run(cycleMilliseconds: Int, payload: Data, limit: Int? = nil,
                           sleeper: any POSSleeper = SystemSleeper(),
                           send: @Sendable (Data) async throws -> Void,
                           progress: @Sendable (Progress) async -> Void = { _ in }) async -> (Progress, Error?) {
        let cycle = min(max(cycleMilliseconds, cycleRange.lowerBound), cycleRange.upperBound)
        var totals = Progress()
        while !Task.isCancelled {
            do {
                try await send(payload)
            } catch {
                return (totals, Task.isCancelled && isCancellation(error) ? nil : error)
            }
            totals.count += 1
            totals.bytes += payload.count
            await progress(totals)
            if let limit, totals.count >= limit { break }
            do { try await sleeper.sleep(for: .milliseconds(cycle)) } catch { break }
        }
        return (totals, nil)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if case TransportError.cancelled? = error as? TransportError { return true }
        return false
    }
}

/// Driver Test dialog (180, §3.16): text printed through the system spooler.
public enum DriverTest {
    /// The seven lines of the original (always Chinese, then three lines of three spaces).
    public static let lines = ["恭喜！", "如果正确打印该信息，", "则说明打印机的驱动已经正确安装!", "驱动测试完成!", "   ", "   ", "   "]
    /// Lines joined for a text job.
    public static var text: String { lines.joined(separator: "\n") + "\n" }
    /// Job title of "Driver print test".
    public static let directTitle = "Driver Test"
    /// Job title of "Printer…" (print dialog).
    public static let dialogTitle = "Xpinter Driver test"

    /// Parse `lpstat -d` output ("system default destination: NAME").
    public static func parseDefaultDestination(_ output: String) -> String? {
        guard let range = output.range(of: "destination:") else { return nil }
        let name = output[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// The default CUPS destination, read with `lpstat -d`.
    public static func defaultQueue() async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/lpstat")
                process.arguments = ["-d"]
                process.environment = ["LC_ALL": "C", "LANG": "C"]
                process.standardOutput = pipe
                process.standardError = Pipe()
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: parseDefaultDestination(String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
