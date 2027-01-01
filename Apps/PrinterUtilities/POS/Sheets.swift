import AppKit
import SwiftUI
import PrinterKit
import PrinterKitUI
import POSTestCore
import PrinterUtilitiesModel

/// Routes a sheet identifier to its view.
struct SheetView: View {
    let sheet: POSSheet

    var body: some View {
        switch sheet {
        case .portSettings: PortSettingsSheet()
        case .blackMark80: BlackMarkSheet(units: .standard)
        case .blackMark76: BlackMarkSheet(units: .p76)
        case .netSettings: NetSettingsSheet()
        case .nvLogo: NVLogoSheet()
        case .nvLogo2: NVLogo2Sheet()
        case .multiLogo: MultiLogoSheet()
        case .raster: RasterSheet()
        case .qr: QRSheet()
        case .dip(let model): DIPSheet(dip: model)
        case .bluetooth: BluetoothSheet()
        case .autoIP: AutoIPSheet()
        case .ping: PingSheet()
        case .driverTest: DriverTestSheet()
        case .paperSaving: PaperSavingSheet()
        case .queuing: QueuingSheet()
        }
    }
}

/// Common sheet frame: title, content and a Done button.
struct SheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    var width: CGFloat = 520
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: POSAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.semibold))
            content
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(verbatim: model.status).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: width)
    }
}

// MARK: - Port Settings (dialog 132)

struct PortSettingsSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = POSSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Port Settings").font(.title3.weight(.semibold))
            Form {
                Section("Serial") {
                    Group {
                        Picker("Data Bits", selection: $draft.dataBits) {
                            ForEach(POSOptions.dataBits, id: \.self) { Text(verbatim: String($0)).tag($0).disabled($0 < 5) }
                        }
                        Picker("Parity", selection: $draft.parity) {
                            ForEach(POSParity.allCases, id: \.self) { Text(verbatim: $0.title).tag($0).disabled(!$0.isSupported) }
                        }
                        Picker("Stop Bits", selection: $draft.stopBits) {
                            ForEach(POSStopBits.allCases, id: \.self) { Text(verbatim: $0.title).tag($0).disabled(!$0.isSupported) }
                        }
                    }
                    .disabled(draft.lockSerial)
                    Toggle("Lock", isOn: $draft.lockSerial)
                }
                Section("Network") {
                    Picker("Connect Timeout", selection: $draft.connectTimeout) {
                        ForEach(POSOptions.connectTimeouts, id: \.self) { Text(verbatim: "\($0)s").tag($0) }
                    }
                    Toggle("Monitor the Printer IP", isOn: $draft.monitorUsesPrinterIP)
                    LabeledContent("Monitor IP") {
                        IPv4Field($draft.monitorIP).frame(width: 180).accessibilityLabel(Text("Monitor IP"))
                    }
                    .disabled(draft.monitorUsesPrinterIP)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    var s = model.settings
                    s.dataBits = draft.dataBits
                    s.parity = draft.parity
                    s.stopBits = draft.stopBits
                    s.lockSerial = draft.lockSerial
                    s.connectTimeout = draft.connectTimeout
                    s.monitorUsesPrinterIP = draft.monitorUsesPrinterIP
                    s.monitorIP = draft.monitorIP
                    model.settings = s
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isTargetLocked())
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { draft = model.settings }
    }
}

// MARK: - Black mark (dialog 181)

struct BlackMarkSheet: View {
    let units: BlackMark.Units
    @EnvironmentObject private var model: POSAppModel

    private var mark: Binding<BlackMark> {
        Binding(get: {
            var m = model.settings.blackMark
            m.units = units
            return m
        }, set: { model.settings.blackMark = $0 })
    }

    var body: some View {
        SheetFrame(title: units == .p76 ? "76 Black Mark" : "80 Black Mark", width: 560) {
            HStack {
                ConfirmedPrinterButton(L("Open Black Mark"), question: L("Turn black mark detection on?")) {
                    await model.send(BlackMark.on, success: L("Open black mark successful!"))
                }
                ConfirmedPrinterButton(L("Close Black Mark"), question: L("Turn black mark detection off?")) {
                    await model.send(BlackMark.off, success: L("Close black mark successful!"))
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                numberRow("Mark-to-mark length (mm)", value: mark.maxLength, range: 50...500) {
                    [POSStep(try mark.wrappedValue.maxLengthCommand())]
                }
                numberRow("Maximum mark width (mm)", value: mark.maxWidth, range: 3...30) {
                    [POSStep(try mark.wrappedValue.maxWidthCommand())]
                }
                GridRow {
                    Text("Offset Direction")
                    Picker("Offset Direction", selection: mark.direction) {
                        Text("Feed").tag(BlackMark.Direction.feed)
                        Text("Back").tag(BlackMark.Direction.back)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                numberRow("Cut position from mark (mm)", value: mark.cutOffset, range: 0...1000) {
                    [POSStep(try mark.wrappedValue.cutOffsetCommand())]
                }
                numberRow("Print start from cut (mm)", value: mark.printStart, range: 0...1000) {
                    [POSStep(try mark.wrappedValue.printStartCommand())]
                }
            }
            HStack {
                Button("Feed to Next Print") { Task { await model.send(mark.wrappedValue.feedToNextPrintTest()) } }
                Button("Feed to Next Cut") { Task { await model.send(mark.wrappedValue.feedToNextCutTest()) } }
                Button("Print a Ticket") { Task { await model.send(mark.wrappedValue.printTicketTest()) } }
            }
        }
    }

    private func numberRow(_ title: String, value: Binding<Int>, range: ClosedRange<Int>,
                           build: @escaping () throws -> [POSStep]) -> some View {
        GridRow {
            Text(L(title))
            HStack {
                TextField(L(title), value: value, format: .number).labelsHidden().frame(width: 80).multilineTextAlignment(.trailing)
                Stepper(L(title), value: value, in: range).labelsHidden()
                ConfirmedPrinterButton(L("Set"), question: L("Change the printer's black mark setting?"),
                                       detail: "\(L(title)) · \(value.wrappedValue)") {
                    await model.send(success: L("Set successful!"), build)
                }
            }
        }
    }
}

// MARK: - Net Settings (dialog 186)

struct NetSettingsSheet: View {
    @EnvironmentObject private var model: POSAppModel

    var body: some View {
        SheetFrame(title: "Net Settings", width: 600) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                addressRow("IP Address", $model.settings.net.ip, L("Set IP"), L("Change the printer's IP address?")) {
                    try model.settings.net.setIPCommand()
                }
                addressRow("Subnet Mask", $model.settings.net.mask, L("Set Mask"), L("Change the printer's subnet mask?")) {
                    try model.settings.net.setMaskCommand()
                }
                addressRow("Gateway", $model.settings.net.gateway, L("Set Gateway"), L("Change the printer's gateway?")) {
                    try model.settings.net.setGatewayCommand()
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ConfirmedPrinterButton(L("Set All Three"), question: L("Change the printer's IP address, mask and gateway?"),
                                           detail: addresses) {
                        await model.send { [POSStep(try model.settings.net.setAddressCommand())] }
                    }
                }
                Divider().gridCellColumns(2)
                GridRow {
                    Text("SSID")
                    TextField("SSID", text: $model.settings.net.ssid).labelsHidden().frame(width: 240)
                }
                GridRow {
                    Text("Wi-Fi Key")
                    TextField("Wi-Fi Key", text: $model.settings.net.key).labelsHidden().frame(width: 240)
                }
                GridRow {
                    Text("Key Type")
                    Picker("Key Type", selection: $model.settings.net.keyType) {
                        ForEach(POSOptions.wifiKeyTypes.indices, id: \.self) { Text(verbatim: POSOptions.wifiKeyTypes[$0]).tag($0) }
                    }
                    .labelsHidden().frame(width: 240)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    HStack {
                        ConfirmedPrinterButton(L("Wi-Fi Set"), question: L("Change the printer's Wi-Fi settings?"),
                                               detail: model.settings.net.ssid) {
                            await model.send { [POSStep(try model.settings.net.wifiCommand(encoding: model.encoding))] }
                        }
                        ConfirmedPrinterButton(L("Set All"), question: L("Change the printer's network and Wi-Fi settings?"),
                                               detail: addresses + "\n" + model.settings.net.ssid) {
                            await model.send { [POSStep(try model.settings.net.setAllCommand(encoding: model.encoding))] }
                        }
                    }
                }
                Divider().gridCellColumns(2)
                GridRow {
                    Text("Wi-Fi Command")
                    HStack {
                        TextField("Wi-Fi Command", text: $model.settings.net.command).labelsHidden().frame(width: 300)
                        Menu {
                            ForEach(POSOptions.wifiCommands, id: \.self) { cmd in
                                Button(cmd) { model.settings.net.command = cmd }
                            }
                        } label: { Label("Presets", systemImage: "list.bullet").labelStyle(.iconOnly) }
                        .fixedSize()
                        ConfirmedPrinterButton(L("CMD Set"), question: L("Send this Wi-Fi command to the printer?"),
                                               detail: model.settings.net.command) {
                            await model.send { [POSStep(try model.settings.net.commandSetCommand(encoding: model.encoding))] }
                        }
                    }
                }
            }
        }
    }

    /// IP address, mask and gateway, as Set All Three sends them.
    private var addresses: String {
        [model.settings.net.ip, model.settings.net.mask, model.settings.net.gateway].joined(separator: " · ")
    }

    private func addressRow(_ title: LocalizedStringKey, _ value: Binding<String>, _ action: String, _ question: String,
                            build: @escaping () throws -> Data) -> some View {
        GridRow {
            Text(title)
            HStack {
                IPv4Field(value).frame(width: 180).accessibilityLabel(Text(title))
                ConfirmedPrinterButton(action, question: question, detail: value.wrappedValue) {
                    await model.send { [POSStep(try build())] }
                }
            }
        }
    }
}

// MARK: - Bluetooth (dialog 187)

struct BluetoothSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var bt = BluetoothSettings()

    var body: some View {
        SheetFrame(title: "Bluetooth Settings") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Toggle("Name", isOn: $bt.setName)
                    TextField("Name", text: $bt.name).labelsHidden().disabled(!bt.setName)
                }
                GridRow {
                    Toggle("PIN", isOn: $bt.setPin)
                    TextField("PIN", text: $bt.pin).labelsHidden().disabled(!bt.setPin)
                }
                GridRow(alignment: .top) {
                    Toggle("User Command", isOn: $bt.sendUserCommand)
                    TextEditor(text: $bt.userCommand)
                        .font(.system(.body, design: .monospaced)).frame(height: 70)
                        .disabled(!bt.sendUserCommand)
                        .accessibilityLabel(Text("User Command"))
                }
            }
            HStack {
                Spacer()
                ConfirmedPrinterButton(L("Set"), question: L("Change the printer's Bluetooth settings?"),
                                       detail: bt.setName ? bt.name : nil) {
                    await model.send(success: L("Set successful!")) { [POSStep(try bt.command(encoding: model.encoding))] }
                }
            }
        }
        .onAppear {
            bt.name = model.settings.bluetoothName
            bt.pin = model.settings.bluetoothPin
        }
    }
}

// MARK: - DIP switches (dialogs 185, 188, 189)

struct DIPSheet: View {
    let dip: DIPModel
    @EnvironmentObject private var model: POSAppModel
    @State private var byte: UInt8 = 0


    var body: some View {
        SheetFrame(title: LocalizedStringKey(dip.title), width: 560) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                ForEach(dip.groups) { group in
                    GridRow {
                        Text(LocalizedStringKey(group.id))
                        Picker(LocalizedStringKey(group.id), selection: Binding(get: { group.selection(in: byte) },
                                                                               set: { byte = group.apply($0, to: byte) })) {
                            ForEach(Array(group.labels(in: byte).enumerated()), id: \.offset) { item in
                                Text(LocalizedStringKey(item.element)).tag(item.offset)
                            }
                        }
                        .pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                    }
                }
            }
            HStack {
                Text(verbatim: String(format: "SW = %02X", byte & ~dip.reservedMask)).monospaced().foregroundStyle(.secondary)
                Spacer()
                ConfirmedPrinterButton(L("Set"), question: L("Write these DIP switch settings to the printer?"),
                                       detail: String(format: "SW = %02X", byte & ~dip.reservedMask)) {
                    let value = byte & ~dip.reservedMask
                    // Store only what the printer received.
                    if await model.send(dip.command(value), success: L("Set successful!")) {
                        model.settings.setDIPSwitch(value, for: dip)
                    }
                }
            }
        }
        .onAppear { byte = model.settings.dipSwitch(for: dip) }
    }
}

// MARK: - Paper saving (dialog 208)

struct PaperSavingSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var selection: [POSCommand.PaperSaving: Int] = [:]

    var body: some View {
        SheetFrame(title: "Paper Saving", width: 600) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                ForEach(POSCommand.PaperSaving.allCases, id: \.self) { fn in
                    GridRow {
                        Text(title(fn))
                        Picker(title(fn), selection: Binding(get: { selection[fn] ?? 0 }, set: { selection[fn] = $0 })) {
                            if fn == .topBlank {
                                Text("Off").tag(0)
                                Text("On").tag(1)
                            } else {
                                ForEach(0..<4, id: \.self) { Text(verbatim: "\(POSOptions.compressionPercents[$0])%").tag($0) }
                            }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        ConfirmedPrinterButton(L("Apply to Printer"), question: L("Change the printer's paper saving setting?"),
                                               detail: "\(L(name(fn))) · \(value(fn))") {
                            await model.send(success: L("Set successful!")) { [POSStep(try POSCommand.paperSaving(fn, index: selection[fn] ?? 0))] }
                        }
                    }
                }
            }
        }
    }

    private func title(_ fn: POSCommand.PaperSaving) -> LocalizedStringKey { LocalizedStringKey(name(fn)) }

    private func value(_ fn: POSCommand.PaperSaving) -> String {
        let index = selection[fn] ?? 0
        if fn == .topBlank { return index == 0 ? L("Off") : L("On") }
        return "\(POSOptions.compressionPercents[index])%"
    }

    private func name(_ fn: POSCommand.PaperSaving) -> String {
        switch fn {
        case .topBlank: return "Remove top blank lines"
        case .middleBlank: return "Compress blank lines"
        case .lineSpacing: return "Compress line spacing"
        case .barcodeHeight: return "Compress barcode height"
        }
    }
}

// MARK: - Queuing (dialog 210)

struct QueuingSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var ticket = QueuingTicket()

    var body: some View {
        SheetFrame(title: "Queuing Ticket") {
            Form {
                TextField("Initial Value", value: $ticket.initialValue, format: .number)
                DatePicker("Date", selection: $ticket.date, displayedComponents: .date)
                Picker("Copies", selection: $ticket.copies) {
                    ForEach(POSOptions.queuingCopies, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
                TextField("Text", text: $ticket.text)
            }
            .formStyle(.grouped)
            HStack {
                ConfirmedPrinterButton(L("Queuing Off"), question: L("Turn queuing tickets off?")) {
                    await model.send(QueuingTicket.offCommand, success: L("Set successful!"))
                }
                Spacer()
                ConfirmedPrinterButton(L("Set"), question: L("Store this queuing ticket in the printer?"),
                                       detail: "\(L("Initial Value")) · \(ticket.initialValue)") {
                    await model.send(success: L("Set successful!")) { [POSStep(try ticket.setCommand(encoding: model.encoding))] }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Driver test (dialog 180)

struct DriverTestSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var queues: [String] = []
    @State private var submitting = false

    var body: some View {
        SheetFrame(title: "Driver Print") {
            HStack {
                Picker("Printer", selection: $model.settings.driverQueue) {
                    Text("System Default").tag("")
                    ForEach(queues, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Button { Task { await reload() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }
            }
            Text(verbatim: DriverTest.lines.prefix(4).joined(separator: "\n"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Printer…") { printWithDialog() }
                Spacer()
                Button("Driver Print Test") { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(submitting || (model.settings.driverQueue.isEmpty && queues.isEmpty))
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        queues = (try? await SpoolerPrinting.queues()) ?? []
    }

    private func submit() async {
        submitting = true
        defer { submitting = false }
        var queue = model.settings.driverQueue
        if queue.isEmpty { queue = await DriverTest.defaultQueue() ?? queues.first ?? "" }
        do {
            let receipt = try await SpoolerPrinting.text(DriverTest.text, queue: queue, title: DriverTest.directTitle)
            model.status = receipt
        } catch { model.report(error) }
    }

    /// The system print dialog, then one page per copy (the dialog handles copies).
    private func printWithDialog() {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.string = DriverTest.text
        view.font = NSFont.systemFont(ofSize: 12)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if !model.settings.driverQueue.isEmpty, let printer = NSPrinter(name: model.settings.driverQueue) { info.printer = printer }
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = DriverTest.dialogTitle
        operation.showsPrintPanel = true
        operation.run()
    }
}

// MARK: - Ping

struct PingSheet: View {
    @EnvironmentObject private var model: POSAppModel

    var body: some View { PingPanel(ping: model.ping) }
}

struct PingPanel: View {
    @EnvironmentObject private var model: POSAppModel
    @ObservedObject var ping: PingModel

    var body: some View {
        SheetFrame(title: "Ping") {
            ScrollViewReader { reader in
                List(Array(ping.lines.enumerated()), id: \.offset) { item in
                    Text(verbatim: item.element).monospaced().id(item.offset)
                }
                .frame(height: 220)
                .onChange(of: ping.lines.count) { count in reader.scrollTo(count - 1) }
            }
            HStack {
                Text(verbatim: model.settings.printerIP).monospaced()
                Spacer()
                if ping.running {
                    Button("Stop") { ping.stop() }
                } else {
                    Button("Start") { model.startPing() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .onAppear { model.pingAppeared() }
        .onDisappear { ping.stop() }
    }
}
