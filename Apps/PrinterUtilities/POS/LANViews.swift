import SwiftUI
import PrinterKit
import PrinterKitUI
import POSTestCore
import PrinterUtilitiesModel

// MARK: - Auto Set IP (dialog 204)

struct AutoIPSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var devices: [AutoIPDevice] = []
    @State private var selection: AutoIPDevice.ID?
    @State private var searching = false
    @State private var ip = ""
    @State private var mask = ""
    @State private var gateway = ""
    @State private var dhcp = false

    private var selected: AutoIPDevice? { devices.first { $0.id == selection } }

    var body: some View {
        SheetFrame(title: "Auto Set IP", width: 620) {
            HStack {
                Button("Search") { Task { await search() } }.disabled(searching)
                if searching { ProgressView().controlSize(.small) }
                Spacer()
            }
            Table(devices, selection: $selection) {
                TableColumn("MAC") { Text(verbatim: $0.macText).monospaced() }
                TableColumn("IP") { Text(verbatim: $0.ip.description) }
                TableColumn("Mask") { Text(verbatim: $0.mask.description) }
                TableColumn("Gateway") { Text(verbatim: $0.gateway.description) }
                TableColumn("Port") { Text(verbatim: String($0.port)) }
                TableColumn("DHCP") { Text(verbatim: $0.dhcp ? "✓" : "") }
            }
            .frame(height: 160)
            .onChange(of: selection) { _ in fill() }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("IP Address")
                    IPv4Field($ip).frame(width: 180).accessibilityLabel(Text("IP Address"))
                }
                GridRow {
                    Text("Subnet Mask")
                    IPv4Field($mask).frame(width: 180).accessibilityLabel(Text("Subnet Mask"))
                }
                GridRow {
                    Text("Gateway")
                    IPv4Field($gateway).frame(width: 180).accessibilityLabel(Text("Gateway"))
                }
            }
            .disabled(dhcp)
            Toggle("DHCP", isOn: $dhcp)
            HStack {
                Button("Test Print") { Task { await testPrint() } }.disabled(IPv4Octets(ip) == nil)
                Spacer()
                ConfirmedPrinterButton(L("Save"), question: L("Send the new network settings to the selected printer?")) {
                    // The device selected here is the destination, not the connection bar's printer.
                    guard let device = selected else {
                        model.report(POSError.noDeviceSelected)
                        return nil
                    }
                    guard let save = model.prepareAutoIPSave(device: device, ip: ip, mask: mask, gateway: gateway, dhcp: dhcp)
                    else { return nil }
                    let exchange = exchange()
                    return PrinterOperation(detail: save.detail, destination: save.destination) {
                        await model.autoIPSave(save, exchange: exchange)
                    }
                }
                .disabled(selected == nil)
            }
        }
    }

    private func exchange() -> DatagramExchange {
        let interface = model.localAddresses.first { $0.address == model.localIP }
        return AutoIP.udpExchange(interface: interface)
    }

    private func search() async {
        searching = true
        defer { searching = false }
        devices = []
        do {
            devices = try await AutoIP.search(exchange: exchange())
            model.status = String(format: L("%lld printers found"), Int64(devices.count))
        } catch { model.report(error) }
    }

    private func fill() {
        guard let device = selected else { return }
        ip = device.ip.description
        mask = device.mask.description
        gateway = device.gateway.description
        dhcp = device.dhcp
    }

    private func testPrint() async {
        let chinese = Locale.current.language.languageCode?.identifier == "zh"
        await model.autoIPTestPrint(ip: ip, chinese: chinese)
    }
}

// MARK: - Net Monitor (dialog 191, modeless)

struct NetMonitorView: View {
    @EnvironmentObject private var model: POSAppModel

    var body: some View { NetMonitorPanel(monitor: model.netMonitor) }
}

struct NetMonitorPanel: View {
    @EnvironmentObject private var model: POSAppModel
    @ObservedObject var monitor: NetMonitorModel

    private let titles: [LocalizedStringKey] = ["Auto-recoverable error", "Unrecoverable error", "Busy", "Paper near end",
                                                "Drawer open", "Feed button", "Cutter", "Cover open", "Paper out", "Online"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                ForEach(0..<5, id: \.self) { row in
                    GridRow {
                        lamp(row * 2)
                        lamp(row * 2 + 1)
                    }
                }
            }
            HStack {
                Text(monitor.state).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(monitor.host ?? model.settings.effectiveMonitorIP):4000").monospaced().foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Stop") { monitor.stop() }.disabled(!monitor.running)
                Button("Start") { model.startNetMonitor() }
                .keyboardShortcut(.defaultAction)
                .disabled(monitor.running || IPv4Octets(model.settings.effectiveMonitorIP) == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        .onDisappear { monitor.stop() }
    }

    private func lamp(_ index: Int) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color(monitor.leds[index])).frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.primary.opacity(0.2)))
            Text(titles[index])
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(stateName(monitor.leds[index])))
    }

    private func color(_ led: MonitorLED) -> Color {
        switch led {
        case .red: return .red
        case .green: return .green
        case .black: return Color(nsColor: .darkGray)
        }
    }

    private func stateName(_ led: MonitorLED) -> LocalizedStringKey {
        switch led {
        case .red: return "Alert"
        case .green: return "Normal"
        case .black: return "Off"
        }
    }
}
