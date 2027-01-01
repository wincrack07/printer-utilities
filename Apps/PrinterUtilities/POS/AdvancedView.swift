import SwiftUI
import PrinterKit
import PrinterKitUI
import POSTestCore
import PrinterUtilitiesModel

/// Advanced window (dialog 140).
struct AdvancedView: View {
    @Environment(\.printerDestinationPin) private var pin
    @Environment(\.printerDestination) private var destination
    @EnvironmentObject private var model: POSAppModel
    @State private var delta = 5
    @State private var printerCodePage: UInt8 = 0
    @State private var inputCodePage = 936
    @State private var barcode: BarcodeSymbology = .upcA
    @State private var barcodeHeight = 129
    @State private var buzzerOn = false
    @State private var p76Density = 1
    @State private var sensitivity = 12
    @State private var sensHigh = false
    @State private var sensitivityHigh = 12
    @State private var printerBaud = 1
    @State private var cutBeepOn = true
    @State private var width = 5
    @State private var closeLid = 0
    @State private var density = 5
    @State private var alarmMode = 0
    @State private var takeTimeout = 10
    @State private var alarmTimeout = 300
    @State private var fontLanguage = 0
    @State private var replayOn = true

    var body: some View {
        Form {
            Section("H Parameter") {
                row("Delta") {
                    Picker("Delta", selection: $delta) {
                        ForEach(0..<16, id: \.self) { Text(verbatim: POSOptions.deltaValues[$0]).tag($0) }
                    }
                    setting("Set Delta", "Change the printer's delta?", POSOptions.deltaValues[delta]) {
                        await model.send { [POSStep(try POSCommand.setDelta(delta))] }
                    }
                    Button("Print H") { Task { await model.send(POSCommand.printH) } }
                }
            }
            Section("Code Page") {
                row("Printer Code Page") {
                    Picker("Printer Code Page", selection: $printerCodePage) {
                        ForEach(PrinterCodePage.all) { Text(verbatim: $0.title).tag($0.number) }
                    }
                    let page = PrinterCodePage.all.first { $0.number == printerCodePage }!
                    setting("Set Code Page", "Change the printer's code page?", page.title) {
                        await model.send(POSCommand.setPrinterCodePage(page))
                    }
                    Button("Print Code Page") { Task { await model.send(POSCommand.printCodePageTable) } }
                }
                row("InputBox Code Page") {
                    Picker("InputBox Code Page", selection: $inputCodePage) {
                        ForEach(WindowsCodePage.supported) { Text(verbatim: $0.title).tag($0.number) }
                    }
                    Button("Set") {
                        model.settings.codePage = inputCodePage
                        model.status = L("Set successful!")
                    }
                }
            }
            Section("NV Logo") {
                HStack {
                    Button("NV Download (1C 70)…") { model.advancedSheet = .nvLogo }
                    Button("NV Download (1D 28)…") { model.advancedSheet = .nvLogo2 }
                    Button("Raster Print (1D 76)…") { model.advancedSheet = .raster }
                }
            }
            Section("Barcode") {
                row("Type") {
                    Picker("Type", selection: $barcode) {
                        ForEach(BarcodeSymbology.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                    Picker("Height", selection: $barcodeHeight) {
                        ForEach(POSOptions.barcodeHeights, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    .frame(width: 130)
                    Button("Print Barcode") {
                        Task { await model.send { [POSStep(try POSCommand.barcodeTest(barcode, height: barcodeHeight))] } }
                    }
                }
                Button("Print 2D Barcode…") { model.advancedSheet = .qr }
            }
            Section("P76") {
                row("Buzzer") {
                    onOffPicker("Buzzer", $buzzerOn)
                    setting("Set Buzzer", "Change the printer's buzzer setting?", onOff(buzzerOn)) {
                        await model.send(POSCommand.buzzer(on: buzzerOn))
                    }
                }
                row("Density") {
                    Picker("P76 Density", selection: $p76Density) {
                        ForEach(0..<3, id: \.self) { Text(verbatim: POSOptions.p76Densities[$0]).tag($0) }
                    }
                    setting("Set", "Change the printer's P76 density?", POSOptions.p76Densities[p76Density]) {
                        await model.send { [POSStep(try POSCommand.p76Density(p76Density))] }
                    }
                }
                Button("Set P76 DIP…") { model.advancedSheet = .dip(.p76e) }
            }
            Section("P80 Black Mark Sensitivity") {
                row("Sensitivity") {
                    levelPicker("Sensitivity", $sensitivity)
                    Toggle("SensH", isOn: $sensHigh)
                    levelPicker("SensH", $sensitivityHigh).disabled(!sensHigh)
                    setting("Set Sensitivity", "Change the printer's black mark sensitivity?",
                            sensHigh ? "\(sensitivity) · SensH \(sensitivityHigh)" : "\(sensitivity)") {
                        await model.send {
                            try POSCommand.sensitivity(level: sensitivity, high: sensHigh ? sensitivityHigh : nil).steps
                        }
                    }
                }
            }
            Section("Interface") {
                row("Baud Rate") {
                    Picker("Baud Rate", selection: $printerBaud) {
                        ForEach(0..<4, id: \.self) { Text(verbatim: String(POSOptions.printerBaudRates[$0])).tag($0) }
                    }
                    ConfirmedPrinterButton(L("Set Baud Rate"), question: L("Change the printer's serial baud rate?"),
                                           detail: String(POSOptions.printerBaudRates[printerBaud])) {
                        await model.send { [POSStep(try POSCommand.printerBaudRate(index: printerBaud))] }
                    }
                }
                row("USB Mode") {
                    ConfirmedPrinterButton(L("USB Printing"), question: L("Switch the printer's USB port to printer class?")) {
                        await model.send(POSCommand.usbMode(virtualCOM: false))
                    }
                    ConfirmedPrinterButton(L("Virtual COM"), question: L("Switch the printer's USB port to virtual COM?")) {
                        await model.send(POSCommand.usbMode(virtualCOM: true))
                    }
                }
                row("USB Port") {
                    ConfirmedPrinterButton(L("Fix USB"), question: L("Use a fixed USB serial number?")) {
                        await model.send(POSCommand.usbSerialNumber(fixed: true))
                    }
                    ConfirmedPrinterButton(L("Random USB"), question: L("Use a random USB serial number?")) {
                        await model.send(POSCommand.usbSerialNumber(fixed: false))
                    }
                }
                HStack {
                    Button("Set P58 DIP…") { model.advancedSheet = .dip(.p58) }
                    Button("Set P80 DIP…") { model.advancedSheet = .dip(.p80) }
                    Button("Set Net…") { model.advancedSheet = .netSettings }
                    Button("Set Bluetooth…") { model.advancedSheet = .bluetooth }
                }
            }
            Section("Black Mark") {
                HStack {
                    Button("Set 80 Black Mark…") { model.advancedSheet = .blackMark80 }
                    Button("Set 76 Black Mark…") { model.advancedSheet = .blackMark76 }
                }
            }
            Section("Paper") {
                row("Cut With Beep") {
                    onOffPicker("Cut With Beep", $cutBeepOn)
                    setting("Set", "Change the printer's cut beep setting?", onOff(cutBeepOn)) {
                        await model.send(POSCommand.cutWithBeep(on: cutBeepOn))
                    }
                }
                row("Width") {
                    Picker("Width", selection: $width) {
                        ForEach(0..<8, id: \.self) { Text(verbatim: "\(POSOptions.paperWidths[$0])mm").tag($0) }
                    }
                    setting("Set Width", "Change the printer's paper width?", "\(POSOptions.paperWidths[width])mm") {
                        await model.send { [POSStep(try POSCommand.paperWidth(index: width))] }
                    }
                }
                row("Close Lid") {
                    Picker("Close Lid", selection: $closeLid) {
                        ForEach(lidOptions.indices, id: \.self) { Text(L(lidOptions[$0])).tag($0) }
                    }
                    setting("Set", "Change what the printer does when the lid closes?", L(lidOptions[closeLid])) {
                        await model.send { [POSStep(try POSCommand.closeLid(index: closeLid))] }
                    }
                }
                row("Density") {
                    Picker("Density", selection: $density) {
                        ForEach(POSOptions.densities, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    setting("Set Density", "Change the printer's print density?", String(density)) {
                        await model.send { [POSStep(try POSCommand.density(level: density))] }
                    }
                }
                HStack {
                    Button("Set Paper Saving…") { model.advancedSheet = .paperSaving }
                    Button("Queuing Set…") { model.advancedSheet = .queuing }
                }
            }
            Section("Sound and Light Alarm") {
                row("Mode") {
                    Picker("Mode", selection: $alarmMode) {
                        ForEach(alarmModes.indices, id: \.self) { Text(L(alarmModes[$0])).tag($0) }
                    }
                }
                row("Take Paper Timeout (s)") {
                    TextField("Take Paper Timeout (s)", value: $takeTimeout, format: .number).labelsHidden().frame(width: 80)
                }
                row("Alarm Timeout (s)") {
                    TextField("Alarm Timeout (s)", value: $alarmTimeout, format: .number).labelsHidden().frame(width: 80)
                    setting("Set", "Change the printer's sound and light alarm?",
                            "\(L(alarmModes[alarmMode])) · \(takeTimeout) s · \(alarmTimeout) s") {
                        await model.send {
                            [POSStep(try POSCommand.alarm(mode: alarmMode, takeTimeout: takeTimeout, alarmTimeout: alarmTimeout))]
                        }
                    }
                }
            }
            Section("Language and Replay") {
                row("Printer Language") {
                    Picker("Printer Language", selection: $fontLanguage) {
                        ForEach(languages.indices, id: \.self) { Text(L(languages[$0])).tag($0) }
                    }
                    setting("Language Set", "Change the printer's language?", L(languages[fontLanguage])) {
                        await model.send { [POSStep(try POSCommand.fontLanguage(index: fontLanguage))] }
                    }
                }
                row("Replay") {
                    onOffPicker("Replay", $replayOn)
                    setting("Replay Set", "Change the printer's replay setting?", onOff(replayOn)) {
                        await model.send(POSCommand.replay(on: replayOn))
                    }
                }
            }
            Section("File") {
                Button("Open File and Send…") { Task { await model.sendFile() } }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 600)
        .onAppear { inputCodePage = model.settings.codePage }
        .sheet(item: $model.advancedSheet) {
            SheetView(sheet: $0)
                .environment(\.printerDestination, destination)
                .environment(\.printerDestinationPin, pin)
        }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        LabeledContent(title) { HStack { content() }.labelsHidden() }
    }

    private let lidOptions = ["Do not cut", "Cut without feed", "Cut and feed"]
    private let alarmModes = ["Off", "Restart cut timer", "Alarm without waiting"]
    private let languages = ["Chinese Simplified", "Chinese Traditional", "Korean", "Japanese"]

    private func onOff(_ on: Bool) -> String { on ? "ON" : "OFF" }

    /// A stored-setting command: asks first, naming the value and the printer.
    private func setting(_ label: String, _ question: String, _ value: String,
                         action: @escaping @MainActor () async -> Void) -> some View {
        ConfirmedPrinterButton(L(label), question: L(question), detail: value, action: action)
    }

    private func onOffPicker(_ title: LocalizedStringKey, _ value: Binding<Bool>) -> some View {
        Picker(title, selection: value) {
            Text(verbatim: "ON").tag(true)
            Text(verbatim: "OFF").tag(false)
        }
        .fixedSize()
    }

    private func levelPicker(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(POSOptions.sensitivities, id: \.self) { Text(verbatim: String($0)).tag($0) }
        }
        .frame(width: 70)
    }
}
