import G80Core
import PrinterKit
import PrinterKitUI
import SwiftUI
import UniformTypeIdentifiers
import PrinterUtilitiesModel

/// G80 Utility tab titles, in tab order.
enum G80Tabs {
  static let titles = [
    "Data Transfer", "Parameter Setting", "NV Logo", "Printer Statistics", "Firmware Upgrade",
    "Advanced",
  ]
}

/// A G80 action that asks first. `prepare` accepts the operation when the alert opens; the
/// alert shows its values and printer, and confirming runs exactly that operation.
struct Confirm: View {
  @EnvironmentObject var m: Model
  let title: String
  var question: String?
  let prepare: @MainActor () -> PrinterOperation?
  init(_ title: String, _ question: String? = nil, prepare: @escaping @MainActor () -> PrinterOperation?) {
    self.title = title
    self.question = question
    self.prepare = prepare
  }
  var body: some View {
    ConfirmedPrinterButton(L(title), question: question.map(L) ?? ask(L(title)), prepare: prepare) { m.run($0) }
  }
}

/// The G80 Utility tool: its header, six tabs and footer. The connection bar and hex
/// console are shared with POS Printer Test and live in the window around it.
struct G80Workspace: View {
  @EnvironmentObject var m: Model
  @ObservedObject var connection: PrinterConnection
  @Binding var tab: Int
  let compact: Bool

  var body: some View {
    VStack(spacing: 12) {
      G80Header(c: connection).disabled(m.blocked)
      TabView(selection: $tab) {
        TransferPanel().tabItem { Text(L(G80Tabs.titles[0])) }.tag(0)
        ParameterPanel().tabItem { Text(L(G80Tabs.titles[1])) }.tag(1)
        GalleryPanel().tabItem { Text(L(G80Tabs.titles[2])) }.tag(2)
        StatisticsPanel().tabItem { Text(L(G80Tabs.titles[3])) }.tag(3)
        FirmwarePanel(active: tab == 4).tabItem { Text(L(G80Tabs.titles[4])) }.tag(4)
        AdvancedPanel(tab: $tab).tabItem { Text(L(G80Tabs.titles[5])) }.tag(5)
      }
      .disabled(m.busy || connection.transport != nil || connection.busy)
      .frame(minHeight: compact ? 165 : 315)
      footer
    }
    .alert(
      Text(verbatim: m.alert ?? ""),
      isPresented: Binding(get: { m.alert != nil }, set: { if !$0 { m.alert = nil } })
    ) {
      Button("OK") { m.alert = nil }
    }
    .onAppear { m.expireAdmin() }  // G025
  }

  private var footer: some View {
    HStack {
      Button(m.monitoring ? L("Stop monitor") : L("Start monitor")) { m.toggleTimer(send: false) }
        .disabled(m.busy || connection.transport != nil || connection.busy)
      Text(verbatim: m.live).lineLimit(2).textSelection(.enabled)
      if let notice = m.notice {
        Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
          .lineLimit(1)
      }
      if m.repeating && tab != 0 { Button(L("Stop sending")) { m.toggleTimer(send: true) } }
      Spacer()
      if m.busy {
        ProgressView().controlSize(.small)
        if (!m.flashing || m.flashCancellable) && !m.finishing { Button(L("Cancel")) { m.cancel() } }
      }
    }
  }
}

/// G80-only controls above the tabs: identity, encoding, restart and the interface test.
struct G80Header: View {
  @EnvironmentObject var m: Model
  @ObservedObject var c: PrinterConnection
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        IdentityRow()
        Spacer()
        Picker(L("Encoding"), selection: $m.encodingOverride) {
          Text(L("Automatic") + " · " + (m.form.encoding == .big5 ? "Big5" : "GB18030")).tag(
            nil as PrinterTextEncoding?)
          ForEach(PrinterTextEncoding.common) { Text(verbatim: $0.description).tag(Optional($0)) }
        }.frame(maxWidth: 278)
      }
      HStack {
        ForEach(Interface.allCases, id: \.self) { kind in
          Toggle(kind.label, isOn: $m.tests.contains(kind)).accessibilityLabel(
            L("Test interfaces") + " " + kind.label)
          Circle().fill(m.lights[kind].map { $0 ? Color.green : .red } ?? .gray).frame(
            width: 7, height: 7
          )
          .accessibilityLabel(
            kind.label + " "
              + (m.lights[kind].map { $0 ? L("Ready") : L("Failed") } ?? L("Untested")))
        }
        Confirm(
          "Test interfaces", "Test checked interfaces, then feed and cut on the selected printer?"
        ) { m.prepare(.interfaceTest(m.tests)) }
        Spacer()
        Confirm("Restart printer") { m.prepare(.restart) }
      }
    }
  }
}

struct IdentityRow: View {
  @EnvironmentObject var m: Model
  var body: some View {
    HStack {
      Text("SN")
      TextField(L("Serial number"), text: $m.serial).frame(minWidth: 105, maxWidth: 220)
      Button(L("Read")) { m.identify() }.accessibilityLabel(L("Read information"))
      Confirm("Set SN") { m.prepareSerial() }.disabled(m.serial.isEmpty)
      if !m.model.isEmpty { Text(verbatim: m.model).lineLimit(1).textSelection(.enabled) }
    }
  }
}

struct TransferPanel: View {
  @EnvironmentObject var m: Model
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Button(L("Open file")) { open() }
        Button(L("Clear")) { m.editor = "" }  // G029
        Toggle("HEX", isOn: Binding(get: { m.hex }, set: m.toggleHex))
        Spacer()
        Confirm("Print", "Feed one line?") { m.prepare(.send([G80.line])) }
        Confirm("Send", "Send the editor contents?") { m.prepareTransfer() }
          .buttonStyle(.borderedProminent)
      }.disabled(m.timing)
      TextEditor(text: $m.editor)
        .font(.system(.body, design: .monospaced))
        .padding(8).background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        .accessibilityLabel(L("Data Transfer"))
      HStack {
        Text(L("Interval"))
        TextField(L("Milliseconds"), text: $m.interval).frame(width: 85).disabled(m.repeating)
        Text("ms")
        Spacer()
        if m.repeating {
          Button(L("Stop sending")) { m.toggleTimer(send: true) }
        } else {
          Confirm("Timed send", "Send the current editor contents repeatedly?") { m.prepareTimedSend() }
        }
      }
    }.padding(18)
  }

  // G030 UTF-8 by default, BOM-aware for UTF-16/32 text.
  private func open() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.plainText, .data]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    m.perform {
      m.editor = try await Task.detached {
        try G80.textFile(Data(contentsOf: url))
      }.value
    }
  }
}
