import Foundation
import Combine

/// An observable record of the bytes exchanged with a printer, for hex consoles.
///
/// Transports call ``record(_:_:note:)`` from any thread; entries are appended
/// on the main actor in the order they were recorded. SwiftUI views observe
/// ``entries`` directly.
@MainActor
public final class TrafficLog: ObservableObject {
    /// Direction or category of an entry.
    public enum Direction: String, Sendable, Codable {
        /// Bytes written to the printer.
        case sent
        /// Bytes read from the printer.
        case received
        /// A connection event (opened, closed). `bytes` is usually empty.
        case info
        /// A failure. `note` holds the message.
        case error
    }

    /// One log line.
    public struct Entry: Identifiable, Sendable, Equatable {
        /// Increasing log entry number, unique across clears.
        public let id: UInt64
        /// Time of the event at the transport.
        public let timestamp: Date
        /// Wire direction or event category.
        public let direction: Direction
        /// Raw payload, empty for connection events.
        public let bytes: Data
        /// Optional description or error detail.
        public let note: String?
    }

    /// Entries, oldest first. Trimmed to ``capacity``.
    @Published public private(set) var entries: [Entry] = []
    /// Maximum number of entries kept. Older entries are dropped.
    public var capacity: Int {
        didSet { trim() }
    }
    /// Total bytes sent since the last ``clear()``.
    @Published public private(set) var bytesSent = 0
    /// Total bytes received since the last ``clear()``.
    @Published public private(set) var bytesReceived = 0

    private var nextID: UInt64 = 0

    /// Keep up to this many recent entries, with a minimum of one.
    public init(capacity: Int = 5_000) {
        self.capacity = capacity
    }

    /// Appends an entry now. Use from the main actor.
    public func append(_ direction: Direction, _ bytes: Data, note: String? = nil, at timestamp: Date = Date()) {
        nextID += 1
        entries.append(Entry(id: nextID, timestamp: timestamp, direction: direction, bytes: bytes, note: note))
        switch direction {
        case .sent: bytesSent += bytes.count
        case .received: bytesReceived += bytes.count
        default: break
        }
        trim()
    }

    /// Records an entry from any thread. The timestamp is taken immediately;
    /// the entry is appended on the main queue, preserving call order.
    public nonisolated func record(_ direction: Direction, _ bytes: Data, note: String? = nil) {
        let now = Date()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.append(direction, bytes, note: note, at: now)
            }
        }
    }

    /// Removes every entry and resets the counters.
    public func clear() {
        entries.removeAll()
        bytesSent = 0
        bytesReceived = 0
    }

    /// The log as text, one entry per line: time, direction, hex bytes, note.
    public func exportText() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return entries.map { e in
            var line = "\(f.string(from: e.timestamp)) "
            switch e.direction {
            case .sent: line += "TX "
            case .received: line += "RX "
            case .info: line += "-- "
            case .error: line += "!! "
            }
            if !e.bytes.isEmpty { line += HexCodec.format(e.bytes) }
            if let note = e.note { line += (e.bytes.isEmpty ? "" : "  ") + note }
            return line
        }.joined(separator: "\n")
    }

    private func trim() {
        let excess = entries.count - max(1, capacity)
        if excess > 0 { entries.removeFirst(excess) }
    }
}
