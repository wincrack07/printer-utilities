import Foundation
import PrinterKit

/// USB printer selection driven by discovery snapshots. It reads descriptors only:
/// it has no transport and never opens or writes to a device.
///
/// - On the first snapshot one printer is selected: the most recently attached when the
///   system reports attach order (USB session IDs), otherwise the first.
/// - A printer that appears later is selected and the connection type switches to USB,
///   unless an operation is running; then it is only listed.
/// - When the selected printer disappears the selection is cleared and ``onRemoved`` runs.
///   If the same printer comes back it is selected again.
/// - Each automatic selection suggests a tool with ``ToolSuggestion``, unless the user chose
///   a tool in this session or an operation is running.
/// - Serial ports and network targets are never selected automatically.
@MainActor
public final class USBAutoDetect: ObservableObject {
    /// What the last snapshot changed, for the status line.
    public enum Event: Equatable, Sendable {
        /// Selected on the first snapshot.
        case found(USBPrinter)
        /// Plugged in and selected.
        case attached(USBPrinter)
        /// Plugged in while an operation was running; listed, not selected.
        case listed(USBPrinter)
        /// The selected printer was unplugged.
        case removed(USBPrinter)
        /// The previously selected printer came back and was selected again.
        case returned(USBPrinter)
    }

    /// Picker value for "first available printer".
    public static let anyPrinter = "*"

    /// Latest snapshot.
    @Published public private(set) var printers: [USBPrinter] = []
    /// Selected printer ID, ``anyPrinter``, or nil.
    @Published public private(set) var selectedID: String?
    /// Connection type of the shared bar. The user may change it freely.
    @Published public var kind: TransportKind { didSet { if kind != oldValue { didChange() } } }
    /// The tool shown.
    @Published public private(set) var tool: Tool
    /// True once the user picked a tool in this session.
    @Published public private(set) var toolChosenManually = false
    /// Last change, or nil before the first snapshot.
    @Published public private(set) var event: Event?

    /// Whether an operation is running. Auto-selection and tool switching wait while true.
    public var isOperationRunning: @MainActor () -> Bool = { false }
    /// Called when the selected printer disappears, to stop work that depends on it.
    public var onRemoved: @MainActor (USBPrinter) -> Void = { _ in }
    /// Called synchronously after the list, the selection or the connection type changed,
    /// once the new values are stored.
    public var didChange: @MainActor () -> Void = {}

    private var started = false
    private var lost: USBPrinter?
    private var arrival: [USBPrinter: UInt64] = [:]
    private var clock: UInt64 = 0

    /// Start with a tool and connection type, for example from saved settings.
    public init(tool: Tool = .g80, kind: TransportKind = .usb) {
        self.tool = tool
        self.kind = kind
    }

    /// The selected printer, if it is present.
    public var selected: USBPrinter? { printers.first { $0.id == selectedID } }

    /// Consume a discovery stream until it ends or the task is cancelled.
    public func run(_ snapshots: AsyncStream<[USBPrinter]>) async {
        for await list in snapshots {
            if Task.isCancelled { return }
            apply(list)
        }
    }

    /// The user picked a printer, ``anyPrinter`` or nothing.
    public func select(_ id: String?) {
        selectedID = id
        lost = nil
        didChange()
    }

    /// The user picked a tool. Automatic suggestions stop for this session.
    public func chooseTool(_ tool: Tool) {
        self.tool = tool
        toolChosenManually = true
    }

    /// Process one snapshot.
    public func apply(_ list: [USBPrinter]) {
        defer { didChange() }
        let old = printers
        let added = list.filter { !old.contains($0) }
        let removed = old.filter { !list.contains($0) }
        for printer in removed { arrival[printer] = nil }
        for printer in added {
            clock += 1
            arrival[printer] = printer.sessionID ?? clock
        }
        printers = list

        if !started {
            started = true
            guard let pick = newest(list) else { return }
            choose(pick, event: .found(pick))
            return
        }

        if let current = old.first(where: { $0.id == selectedID }), removed.contains(current) {
            selectedID = nil
            lost = current
            event = .removed(current)
            onRemoved(current)
        }

        guard !added.isEmpty else { return }
        if let lost, let back = added.first(where: { Self.same($0, lost) }) {
            choose(back, event: .returned(back))
        } else if let pick = newest(added) {
            choose(pick, event: .attached(pick))
        }
    }

    private func choose(_ printer: USBPrinter, event: Event) {
        if isOperationRunning() {
            self.event = .listed(printer)
            return
        }
        selectedID = printer.id
        lost = nil
        kind = .usb
        self.event = event
        if !toolChosenManually { tool = ToolSuggestion.tool(for: printer) }
    }

    private func newest(_ list: [USBPrinter]) -> USBPrinter? {
        guard list.allSatisfy({ $0.sessionID != nil }) else { return list.first }
        return list.max { (arrival[$0] ?? 0) < (arrival[$1] ?? 0) }
    }

    /// The same physical printer: same serial number when both report one, otherwise the
    /// same vendor, product, port and interface.
    static func same(_ a: USBPrinter, _ b: USBPrinter) -> Bool {
        guard a.vendorID == b.vendorID, a.productID == b.productID else { return false }
        if let s = a.serialNumber, let t = b.serialNumber, !s.isEmpty, !t.isEmpty { return s == t }
        return a.id == b.id
    }
}
