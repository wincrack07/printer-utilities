import POSTestCore
import PrinterKit
import PrinterKitUI
import SwiftUI
import UtilitiesCore
import PrinterUtilitiesModel

/// The one connection bar: type, target, refresh, status and the console switch.
struct SharedConnectionBar: View {
  @ObservedObject var app: AppModel
  @Binding var console: Bool
  @State private var restarts = false

  private var kind: Binding<TransportKind> {
    Binding(get: { app.detect.kind }, set: { app.setKind($0) })
  }
  private var usb: Binding<String?> {
    Binding(get: { app.detect.selectedID }, set: { app.selectUSB($0) })
  }
  private var settings: Binding<POSSettings> {
    Binding(get: { app.pos.settings }, set: { value in app.updateSettings { $0 = value } })
  }

  var body: some View {
    HStack(spacing: 10) {
      Group {
        Picker(L("Connection"), selection: kind) {
          Text(verbatim: "USB").tag(TransportKind.usb)
          Text(L("Serial")).tag(TransportKind.serial)
          Text(L("Network")).tag(TransportKind.tcp)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        switch app.detect.kind {
        case .usb: usbPicker
        case .serial: serialPickers
        default: networkField
        }
        Button {
          Task { await app.refresh() }
        } label: {
          Image(systemName: "arrow.clockwise").accessibilityLabel(L("Refresh"))
        }
      }.disabled(app.barLocked)
      Spacer(minLength: 8)
      // A frame stopped partway: nothing is sent until the printer was switched off and on.
      // Each is named and acknowledged on its own; several fold into one compact list.
      if app.quarantined.count == 1, let entry = app.quarantined.first {
        Label(String(format: L("Switch %@ off and on"), entry.name), systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange).lineLimit(1)
        Button(L("Restarted")) { app.acknowledgeRestart(entry.id) }
      } else if !app.quarantined.isEmpty {
        Button { restarts.toggle() } label: {
          Label(String(format: L("Switch %lld printers off and on"), Int64(app.quarantined.count)),
                systemImage: "exclamationmark.triangle")
        }
        .foregroundStyle(.orange)
        .popover(isPresented: $restarts) {
          Grid(alignment: .leading) {
            ForEach(app.quarantined) { entry in
              GridRow {
                Text(verbatim: entry.name).lineLimit(1)
                Button(L("Restarted")) { app.acknowledgeRestart(entry.id) }
              }
            }
          }
          .padding()
        }
      }
      if let activity = app.gate.longActivity {
        Label(activity.name, systemImage: "lock").foregroundStyle(.orange).lineLimit(1)
          .accessibilityLabel(GateText.owner(activity.owner) + " · " + activity.name)
      } else if !app.status.isEmpty {
        Text(verbatim: app.status).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
      }
      if console {
        if app.consoleElsewhere, let printer = app.consolePrinter {
          // The console stays on the printer it connected to.
          Label(String(format: L("Console: %@"), printer), systemImage: "terminal")
            .foregroundStyle(.orange).lineLimit(1)
        }
        Button(app.consoleLease == nil ? L("Connect console") : L("Disconnect console")) {
          Task { await app.toggleConsole() }
        }
        .disabled(
          app.connection.state == .closing
            || (app.consoleLease == nil && (!canOpenConsole || app.operationRunning)))
      }
      Button {
        console.toggle()
      } label: {
        Label(L("Hex console"), systemImage: "terminal")
      }.disabled(app.consoleLease != nil)
    }
  }

  private var canOpenConsole: Bool {
    let c = app.connection
    switch c.kind {
    case .usb: return c.selectedUSB != nil
    case .tcp: return IPv4Field.isValid(c.host, requireHost: true)
    default: return c.canConnect
    }
  }

  private var usbPicker: some View {
    Picker(L("Printer"), selection: usb) {
      Text(L("Select a printer")).tag(nil as String?)
      Text(L("Any printer")).tag(Optional(USBAutoDetect.anyPrinter))
      ForEach(app.detect.printers) { Text(verbatim: $0.detailName).tag(Optional($0.id)) }
    }.labelsHidden().fixedSize()
  }

  @ViewBuilder private var serialPickers: some View {
    Picker(L("Serial port"), selection: settings.serialPath) {
      Text(L("Select port")).tag("")
      ForEach(app.connection.serialDevices) { Text(verbatim: $0.path).tag($0.path) }
      let path = app.pos.settings.serialPath
      if !path.isEmpty && !app.connection.serialDevices.contains(where: { $0.path == path }) {
        Text(verbatim: path).tag(path)
      }
    }.labelsHidden().fixedSize()
    Picker(L("Baud"), selection: settings.baudRate) {
      ForEach(POSOptions.baudRates, id: \.self) { Text(verbatim: String($0)).tag($0) }
    }.labelsHidden().fixedSize()
    Picker(L("Flow Control"), selection: settings.flowControl) {
      ForEach(POSFlowControl.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
    }.labelsHidden().fixedSize()
  }

  @ViewBuilder private var networkField: some View {
    IPv4Field(settings.printerIP).frame(width: 160).accessibilityLabel(L("Printer IP"))
    Text(verbatim: "9100").monospacedDigit()
  }
}

/// The shared traffic log and hex editor, collapsible below either tool. Its connect
/// button sits in the connection bar.
struct ConsolePanel: View {
  @ObservedObject var app: AppModel
  let tool: Tool

  var body: some View {
    // HexConsole needs about 320 pt: two button rows, three 10 pt gaps, a 140 pt log and
    // a 70 pt editor. 330 pt fits either tool on a 900 pt screen; the tool above shrinks.
    HexConsole(app.connection, mode: tool == .g80 ? .strictG80 : .lenient, prepare: app.prepareConsoleSend) {
      await app.runConsole($0)
    }
    .frame(height: 330)
      .layoutPriority(1)
  }
}
