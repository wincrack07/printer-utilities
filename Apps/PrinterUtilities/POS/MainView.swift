import SwiftUI
import UniformTypeIdentifiers
import PrinterKit
import PrinterKitUI
import POSTestCore
import PrinterUtilitiesModel

struct MainView: View {
    @Environment(\.printerDestination) private var destination
    @Environment(\.printerDestinationPin) private var pin
    /// True while the shared console is open: the editor gives up height.
    var compact = false
    @EnvironmentObject private var model: POSAppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            POSPortPanel()
            ContentPanel(compact: compact)
            ActionBar()
            Divider()
            HStack(alignment: .firstTextBaseline) {
                if model.busy { ProgressView().controlSize(.small) }
                Text(verbatim: model.status.isEmpty ? " " : model.status)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .accessibilityLabel(Text("Status"))
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: PrintJobBuilder.clockText(context.date)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $model.mainSheet) {
            SheetView(sheet: $0)
                .environment(\.printerDestination, destination)
                .environment(\.printerDestinationPin, pin)
        }
        .alert(Text("Different subnet"), isPresented: Binding(get: { model.subnetPrompt != nil },
                                                             set: { if !$0 { model.subnetPrompt = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Send Anyway") { Task { await model.sendAnyway() } }
        } message: {
            Text(verbatim: model.subnetPrompt?.message ?? "")
        }
        .onAppear {
            if let id = Launch.posWindow { openWindow(id: id) }
        }
    }
}

// MARK: - Connection

/// POS-only connection options. Port, device, baud, flow control and printer IP are in the shared bar.
struct POSPortPanel: View {
    @EnvironmentObject private var model: POSAppModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 18) {
                    Picker("Printer", selection: $model.settings.model) {
                        ForEach(PrinterModel.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).fixedSize()
                    if model.settings.port == .com {
                        Button("Port Settings…") { model.mainSheet = .portSettings }
                    }
                    Spacer()
                }
                if model.settings.port == .net { NetPanel() }
            }
            .padding(6)
        }
    }
}

struct NetPanel: View {
    @EnvironmentObject private var model: POSAppModel
    @Environment(\.printerDestination) private var destination
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Local IP")
                HStack {
                    Picker("Local IP", selection: $model.localIP) {
                        if model.localAddresses.isEmpty { Text(verbatim: "—").tag("") }
                        ForEach(model.localAddresses) { Text(verbatim: "\($0.address) (\($0.name))").tag($0.address) }
                    }
                    .labelsHidden().frame(width: 220)
                    Button("Refresh") { model.refreshLocalIP() }
                    Divider().frame(height: 18)
                    Button("Connect") { Task { await model.connectTest() } }
                    Button("Ping") { model.mainSheet = .ping }
                    Button("Net Monitor") { openWindow(id: "netmonitor") }
                    Button("Auto Set IP…") { model.mainSheet = .autoIP }
                }
            }
            GridRow {
                Text("New IP")
                HStack {
                    IPv4Field($model.newIP).frame(width: 220).accessibilityLabel(Text("New IP"))
                    ConfirmedPrinterButton(L("Set New IP"), question: L("Change the printer's IP address?")) {
                        model.prepareNewIP().map { operation in
                            PrinterOperation(detail: operation.newIP.description, destination: destination) {
                                await model.setNewIP(operation)
                            }
                        }
                    }
                    .disabled(IPv4Octets(model.newIP) == nil)
                    ConfirmedPrinterButton(L("DHCP Open"), question: L("Turn on DHCP on the printer?")) {
                        await model.send(POSCommand.dhcp(enabled: true))
                    }
                    ConfirmedPrinterButton(L("DHCP Close"), question: L("Turn off DHCP on the printer?")) {
                        await model.send(POSCommand.dhcp(enabled: false))
                    }
                }
            }
            GridRow {
                Text("New ID")
                HStack {
                    IPv4Field($model.newID).frame(width: 220).accessibilityLabel(Text("New ID"))
                    ConfirmedPrinterButton(L("New ID"), question: L("Change the printer's ID?")) {
                        model.prepareNewID().map { operation in
                            PrinterOperation(detail: operation.newIP.description, destination: destination) {
                                await model.setNewID(operation)
                            }
                        }
                    }
                        .disabled(IPv4Octets(model.newID) == nil)
                }
            }
        }
        .onAppear { model.refreshLocalIP() }
    }
}

// MARK: - Content

struct ContentPanel: View {
    var compact = false
    @EnvironmentObject private var model: POSAppModel
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Picker("Content", selection: $model.tabIndex) {
                    ForEach(0..<3, id: \.self) { Text(verbatim: "\($0 + 1)").tag($0) }
                }
                .pickerStyle(.segmented).fixedSize()
                Toggle("HEX", isOn: Binding(get: { model.currentTab.hexMode }, set: { _ in model.toggleHex() }))
                Button("Clear") { model.clearContent() }
                Spacer()
                Stepper(value: $model.settings.copies, in: PrintJobBuilder.copiesRange) {
                    HStack(spacing: 4) {
                        Text("Rep")
                        TextField("Rep", value: $model.settings.copies, format: .number)
                            .labelsHidden().frame(width: 54).multilineTextAlignment(.trailing)
                    }
                }
                Toggle("No.", isOn: $model.numbered)
                Toggle("Timestamp", isOn: $model.timestamp)
            }
            TextEditor(text: Binding(get: { model.currentTab.text }, set: { model.currentTab.text = $0 }))
                .font(.system(.body, design: model.currentTab.hexMode ? .monospaced : .default))
                .frame(minHeight: compact ? 70 : 160)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.3)))
                .accessibilityLabel(Text("Content"))
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    guard let provider = providers.first else { return false }
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in model.load(url) } }
                    }
                    return true
                }
            HStack(spacing: 14) {
                Toggle("AutoSend", isOn: Binding(get: { model.autoSending }, set: { model.setAutoSend($0) }))
                HStack(spacing: 4) {
                    Text("Cycle")
                    TextField("Cycle", value: $model.settings.cycle, format: .number)
                        .labelsHidden().frame(width: 70).multilineTextAlignment(.trailing)
                    Text(verbatim: "ms")
                }
                .disabled(model.autoSending)
                Toggle("CutPaper", isOn: $model.autoSendCut).disabled(model.autoSending)
                Spacer()
            }
            .onChange(of: model.settings.cycle) { value in
                let clamped = min(max(value, AutoSend.cycleRange.lowerBound), AutoSend.cycleRange.upperBound)
                if clamped != value { model.settings.cycle = clamped }
            }
        }
    }
}

// MARK: - Actions

struct ActionBar: View {
    @EnvironmentObject private var model: POSAppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 10) {
            Button("Print") { Task { await model.printContent() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.autoSending)
            Button("Cut Paper") { Task { await model.send(POSCommand.cutPaper) } }
            Button("Open Cash Drawer") { Task { await model.send(POSCommand.openCashDrawer) } }
            Button("Traditional") {
                Task { await model.send { try POSCommand.traditional(model.settings.model).steps } }
            }
            Button("Print Self Test Page") { Task { await model.send(POSCommand.selfTest) } }
            ConfirmedPrinterButton(L("Restore Factory"), question: L("Restore the printer's factory settings?")) {
                await model.send(POSCommand.restoreFactory)
            }
            Spacer()
            Button("Driver Print…") { model.mainSheet = .driverTest }
            Button("Advanced…") { openWindow(id: "advanced") }
        }
    }
}
