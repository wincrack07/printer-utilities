import SwiftUI
import PrinterKit

private struct PrinterDestinationKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct PrinterDestinationPinKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> (any Sendable)?)? = nil
}

extension EnvironmentValues {
    /// The printer the surrounding controls send to, named in every confirmation.
    public var printerDestination: String? {
        get { self[PrinterDestinationKey.self] }
        set { self[PrinterDestinationKey.self] = newValue }
    }

    /// Captures the destination when a confirmation opens. The value is the app's own; the
    /// confirmed action runs with it in ``PrinterDestinationPin/current``.
    public var printerDestinationPin: (@MainActor @Sendable () -> (any Sendable)?)? {
        get { self[PrinterDestinationPinKey.self] }
        set { self[PrinterDestinationPinKey.self] = newValue }
    }
}

/// The destination a confirmation captured when it opened, available to the confirmed action
/// and to every model call it makes in the same task.
public enum PrinterDestinationPin {
    /// The captured destination, or nil outside a confirmed action.
    @TaskLocal public static var current: (any Sendable)?
}

/// What a confirmation shows and runs, fixed when it opens.
public struct PrinterOperation {
    /// The values written, if any. Never a secret.
    public let detail: String?
    /// The printer the operation goes to.
    public let destination: String?
    /// The work, with the values and destination above.
    public let run: @MainActor () async -> Void

    /// An operation whose values and destination were fixed by the caller.
    public init(detail: String? = nil, destination: String?, run: @escaping @MainActor () async -> Void) {
        self.detail = detail
        self.destination = destination
        self.run = run
    }

    /// The alert's message: the values, then the printer.
    public var message: String {
        [detail, destination].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A destructive action that requires confirmation and cannot run twice concurrently.
/// Supply already localized labels for the action and confirmation question. When the
/// button is clicked, an immutable ``PrinterOperation`` is taken: the alert shows its values
/// and destination, and confirming runs exactly that operation.
public struct ConfirmedPrinterButton: View {
    private let label: String
    private let question: String
    private let prepare: (@MainActor () -> PrinterOperation?)?
    private let detail: String?
    private let action: (@MainActor () async -> Void)?
    @State private var pending: PrinterOperation?
    @State private var running = false
    @Environment(\.printerDestination) private var destination
    @Environment(\.printerDestinationPin) private var pin

    /// The action runs on the main actor and may await transport operations. `detail` names
    /// the value being written. When the alert opens, the detail, the environment's
    /// destination and its ``EnvironmentValues/printerDestinationPin`` are captured; the
    /// action runs with that pin in ``PrinterDestinationPin/current``.
    public init(_ label: String, question: String, detail: String? = nil, action: @escaping @MainActor () async -> Void) {
        self.label = label
        self.question = question
        self.detail = detail
        self.action = action
        prepare = nil
    }

    /// `prepare` runs when the button is clicked and fixes the operation's values and
    /// destination; nil opens no alert (prepare reports why).
    public init(_ label: String, question: String, prepare: @escaping @MainActor () -> PrinterOperation?) {
        self.label = label
        self.question = question
        self.prepare = prepare
        detail = nil
        action = nil
    }

    private func snapshot() -> PrinterOperation? {
        if let prepare { return prepare() }
        guard let action else { return nil }
        let captured = pin?()
        return PrinterOperation(detail: detail, destination: destination) {
            await PrinterDestinationPin.$current.withValue(captured) { await action() }
        }
    }

    /// Confirmation alert and progress state.
    public var body: some View {
        Button { pending = snapshot() } label: {
            HStack {
                if running { ProgressView().controlSize(.small) }
                Text(verbatim: label)
            }
        }
        .disabled(running)
        .alert(Text(verbatim: question), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { operation in
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(role: .destructive) {
                guard !running else { return }
                running = true
                Task { @MainActor in
                    defer { running = false }
                    await operation.run()
                }
            } label: { Text(verbatim: label) }
        } message: { operation in
            Text(verbatim: operation.message)
        }
    }
}

/// Scrollable, selectable wire log that follows the latest event.
public struct TrafficLogView: View {
    @ObservedObject private var log: TrafficLog
    /// Observe this session's traffic.
    public init(_ log: TrafficLog) { self.log = log }
    /// Rows contain a timestamp, direction, bytes and optional event detail.
    public var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(log.entries) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(entry.timestamp, format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                            switch entry.direction {
                            case .sent: Text(verbatim: "TX").foregroundStyle(.blue)
                            case .received: Text(verbatim: "RX").foregroundStyle(.green)
                            case .info: Image(systemName: "info.circle")
                            case .error: Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                            }
                            Text(verbatim: [entry.bytes.hexString, entry.note ?? ""].filter { !$0.isEmpty }.joined(separator: " "))
                                .fixedSize(horizontal: false, vertical: true)
                        }.id(entry.id)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .onChange(of: log.entries.last?.id) { id in
                if let id { reader.scrollTo(id, anchor: .bottom) }
            }
        }
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Hex editor, explicit read/send controls and traffic log.
public struct HexConsole: View {
    @ObservedObject private var session: PrinterConnection
    @State private var input = ""
    private let mode: HexCodec.Mode
    /// Use strictG80 to accept only ASCII spaces and complete byte pairs.
    public init(_ session: PrinterConnection, mode: HexCodec.Mode = .lenient) {
        self.session = session
        self.mode = mode
    }

    /// The editor never sends on return or on connection.
    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Traffic", bundle: .module).font(.headline)
                Spacer()
                Button { session.log.clear() } label: { Text("Clear", bundle: .module) }
            }
            TrafficLogView(session.log).frame(minHeight: 140)
            HStack {
                Text(verbatim: "HEX").font(.headline)
                Spacer()
                Button { Task { await session.perform() } } label: { Text("Read", bundle: .module) }
                    .disabled(session.transport == nil || session.busy)
                ConfirmedPrinterButton(String(localized: "Send", bundle: .module),
                                       question: String(localized: "Send these bytes to the printer?", bundle: .module)) {
                    // The bytes are fixed when the alert opens and shown in it.
                    let data: Data
                    do { data = try HexCodec.parse(input, mode: mode) } catch {
                        session.log.append(.error, Data(), note: error.localizedDescription)
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    return PrinterOperation(detail: data.hexString, destination: session.transport?.endpoint.displayName) {
                        await session.perform(data)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.transport == nil || session.busy || input.isEmpty)
            }
            TextEditor(text: $input)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 70, idealHeight: 96, maxHeight: 140)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(Text(verbatim: "HEX"))
        }
    }
}

/// Minimal launch window used by both utilities.
public struct PrinterShell: View {
    @StateObject private var session = PrinterConnection()
    private let mode: HexCodec.Mode
    /// Select the application's console syntax.
    public init(mode: HexCodec.Mode = .lenient) { self.mode = mode }
    /// Connection bar and console in a single window.
    public var body: some View {
        VStack(spacing: 14) {
            ConnectionBar(session)
            Divider()
            HexConsole(session, mode: mode)
        }
        .padding(18)
        .frame(minWidth: 700, minHeight: 420)
        .onDisappear { Task { await session.disconnect() } }
    }
}
