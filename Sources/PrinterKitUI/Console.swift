import SwiftUI
import PrinterKit

/// What a confirmation shows, read from the very operation it runs: the alert cannot name
/// one value or printer and send another.
public protocol PrinterConfirmable {
    /// The values written, if any. Never a secret.
    var confirmationDetail: String? { get }
    /// The printer the operation goes to.
    var confirmationDestination: String? { get }
}

extension PrinterConfirmable {
    /// The alert's message: the values, then the printer.
    public var confirmationMessage: String {
        [confirmationDetail, confirmationDestination].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A destructive action that requires confirmation and cannot run twice concurrently.
/// Supply already localized labels for the action and confirmation question. When the
/// button is clicked, `prepare` takes an immutable operation: the alert shows its values and
/// destination, and confirming hands exactly that operation to `perform`.
public struct ConfirmedPrinterButton<Operation: PrinterConfirmable>: View {
    private let label: String
    private let question: String
    private let prepare: @MainActor () -> Operation?
    private let perform: @MainActor (Operation) async -> Void
    @State private var pending: Operation?
    @State private var running = false

    /// `prepare` runs when the button is clicked and fixes the operation; nil opens no alert
    /// (prepare reports why). `perform` runs the operation the alert showed.
    public init(_ label: String, question: String, prepare: @escaping @MainActor () -> Operation?,
                perform: @escaping @MainActor (Operation) async -> Void) {
        self.label = label
        self.question = question
        self.prepare = prepare
        self.perform = perform
    }

    /// Confirmation alert and progress state.
    public var body: some View {
        Button { pending = prepare() } label: {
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
                let perform = self.perform
                Task { @MainActor in
                    defer { running = false }
                    await perform(operation)
                }
            } label: { Text(verbatim: label) }
        } message: { operation in
            Text(verbatim: operation.confirmationMessage)
        }
    }
}

/// A console write prepared for one connection of a ``PrinterConnection``.
public struct ConsoleWrite: PrinterConfirmable, Sendable {
    /// The bytes, fixed when the alert opened.
    public let data: Data
    /// The connection they were prepared for.
    public let connection: UInt64
    /// The connection's endpoint then.
    public let endpoint: String?

    public var confirmationDetail: String? { data.hexString }
    public var confirmationDestination: String? { endpoint }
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
public struct HexConsole<Operation: PrinterConfirmable>: View {
    @ObservedObject private var session: PrinterConnection
    @State private var input = ""
    private let mode: HexCodec.Mode
    private let prepare: @MainActor (Data) -> Operation?
    private let perform: @MainActor (Operation) async -> Void

    /// Use strictG80 to accept only ASCII spaces and complete byte pairs. `prepare` fixes a
    /// send's operation when its alert opens; `perform` runs it.
    public init(_ session: PrinterConnection, mode: HexCodec.Mode = .lenient,
                prepare: @escaping @MainActor (Data) -> Operation?, perform: @escaping @MainActor (Operation) async -> Void) {
        self.session = session
        self.mode = mode
        self.prepare = prepare
        self.perform = perform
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
                Button { Task { await session.read() } } label: { Text("Read", bundle: .module) }
                    .disabled(session.transport == nil || session.busy)
                ConfirmedPrinterButton(String(localized: "Send", bundle: .module),
                                       question: String(localized: "Send these bytes to the printer?", bundle: .module)) {
                    // The bytes and the connection are fixed when the alert opens and shown in it.
                    let data: Data
                    do { data = try HexCodec.parse(input, mode: mode) } catch {
                        session.log.append(.error, Data(), note: error.localizedDescription)
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    return prepare(data)
                } perform: { operation in
                    await perform(operation)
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

extension HexConsole where Operation == ConsoleWrite {
    /// A console that writes to `session` directly: each send is fixed to the connection open
    /// when its alert opened and refused on any other.
    public init(_ session: PrinterConnection, mode: HexCodec.Mode = .lenient) {
        self.init(session, mode: mode) { data in
            guard session.state == .connected else { return nil }
            return ConsoleWrite(data: data, connection: session.connectionID, endpoint: session.transport?.endpoint.displayName)
        } perform: { write in
            await session.write(write.data, connection: write.connection)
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
