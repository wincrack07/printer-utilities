import POSTestCore
import PrinterKit
import PrinterKitUI
import SwiftUI
import UtilitiesCore
import PrinterUtilitiesModel

/// One everyday job: its title, the current values and the controls that change them.
/// Only controls the printer's command set has are shown (`HomeModel.offers`).
struct JobCard: View {
  let job: HomeJob
  let family: Tool
  @ObservedObject var home: HomeModel

  /// A setting's result shows under its own row; tests and the sample report here.
  private var reportsHere: Bool { !(home.messageSources[job]?.changesSetting ?? false) }

  var body: some View {
    GroupBox {
      VStack(alignment: .leading, spacing: 12) {
        content
        if reportsHere {
          if home.running.contains(job) {
            ProgressView().controlSize(.small)
          } else if let message = home.messages[job] {
            ResultLine(message: message, job: job, home: home)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(8)
      .disabled(!home.idle)
    } label: {
      Label(L(job.title), systemImage: job.symbol).font(.headline)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(L(job.title))
  }

  @ViewBuilder private var content: some View {
    switch job {
    case .network: NetworkControls(family: family, home: home)
    case .beep:
      SwitchRow(control: .cutBeep, home: home)
      if home.offers(.beeper) { SwitchRow(control: .beeper, home: home) }
    case .characters:
      if home.offers(.chineseMode) { SwitchRow(control: .chineseMode, home: home) }
      CharacterSetRow(home: home)
    case .paper:
      WidthRow(family: family, home: home)
      if home.offers(.autoCut) { SwitchRow(control: .autoCut, home: home) }
      DensityRow(family: family, home: home)
    case .test:
      HStack {
        Button(L("Print test page")) { Task { await home.send(.testPage) } }
        Button(L("Cut paper")) { Task { await home.send(.cut) } }
        Button(L("Open drawer")) { Task { await home.send(.drawer) } }
      }
    }
  }
}

/// A result line that leaves once read: a success after a few seconds, a failure when the
/// next action replaces it.
private struct ResultLine: View {
  let message: HomeMessage
  let job: HomeJob
  @ObservedObject var home: HomeModel

  var body: some View {
    MessageLine(message: message)
      .task(id: message) {
        guard !message.failed else { return }
        try? await Task.sleep(for: .seconds(6))
        home.dismiss(message, for: job)
      }
  }
}

/// A stored setting's Set button: shown only while its row holds a change (or always, and
/// disabled until then, when `alwaysShown`), and asks first, naming the value and the printer.
private struct SetButton: View {
  let control: HomeControl
  var label = L("Set")
  var alwaysShown = false
  @ObservedObject var home: HomeModel

  var body: some View {
    let pending = home.pending(control)
    let shown = pending || alwaysShown
    ConfirmedPrinterButton(label, question: L(control.question)) {
      home.request(control).flatMap(home.prepare)
    } perform: { operation in
      await home.run(operation)
    }
    .accessibilityLabel(label + " · " + L(control.title))
    // Kept in the layout so the row does not move when a change appears.
    .opacity(shown ? 1 : 0)
    .disabled(!pending)
    .accessibilityHidden(!shown)
  }
}

/// One setting: its title, the value shown (chosen, else read), Set while it differs, and
/// the last result under it. A G80 value not read yet is dimmed until Read settings.
private struct SettingRow<Value: View>: View {
  let control: HomeControl
  @ObservedObject var home: HomeModel
  @ViewBuilder let value: () -> Value

  var body: some View {
    let waiting = home.awaitsRead(control)
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent {
        HStack {
          value()
          if !home.setByHardwareSwitches(control) { SetButton(control: control, home: home) }
        }
        .disabled(waiting)
      } label: {
        Text(L(control.title)).foregroundStyle(waiting ? .secondary : .primary)
      }
      RowResult(control: control, home: home)
    }
  }
}

/// The last result of a setting, under its row.
private struct RowResult: View {
  let control: HomeControl
  @ObservedObject var home: HomeModel

  var body: some View {
    let job = control.job
    if home.messageSources[job] == control, let message = home.messages[job] {
      ResultLine(message: message, job: job, home: home)
    }
  }
}

/// An on/off setting: nothing selected until its value is known or chosen.
private struct SwitchRow: View {
  let control: HomeControl
  @ObservedObject var home: HomeModel

  private var choice: Binding<Bool?> {
    Binding(get: { home.choice(control) }, set: { home.form.switches[control] = $0 })
  }

  var body: some View {
    SettingRow(control: control, home: home) {
      if home.setByHardwareSwitches(control) {
        Text(L("DIP switches")).foregroundStyle(.secondary)
      } else {
        Picker(L(control.title), selection: choice) {
          Text(L("On")).tag(Bool?.some(true))
          Text(L("Off")).tag(Bool?.some(false))
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
      }
    }
  }
}

/// A menu of values, showing `unknown` while nothing is chosen or read.
private struct ValuePicker<Tag: Hashable>: View {
  let title: String
  let selection: Binding<Tag?>
  let unknown: String
  let items: [(tag: Tag, text: String)]

  var body: some View {
    Picker(title, selection: selection) {
      if selection.wrappedValue == nil { Text(verbatim: unknown).tag(Tag?.none) }
      ForEach(items, id: \.tag) { Text(verbatim: $0.text).tag(Tag?.some($0.tag)) }
    }
    .labelsHidden().fixedSize()
  }
}

private struct CharacterSetRow: View {
  @ObservedObject var home: HomeModel

  private var choice: Binding<HomeCharacterSet?> {
    Binding(get: { home.characterSetChoice }, set: { home.form.characterSet = $0 })
  }

  var body: some View {
    SettingRow(control: .characterSet, home: home) {
      // A table Home does not list shows by its own name.
      ValuePicker(title: L("Character set"), selection: choice, unknown: home.value(.characterSet) ?? "—",
                  items: HomeCharacterSet.all.map { ($0, L($0.id)) })
    }
    HStack {
      Spacer()
      Button {
        Task { await home.send(.printSample(home.sampleCharacterSet)) }
      } label: {
        Label(L("Print characters"), systemImage: "textformat")
      }
    }
  }
}

private struct WidthRow: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  private var choice: Binding<Int?> { Binding(get: { home.widthChoice }, set: { home.form.widthIndex = $0 }) }

  var body: some View {
    let widths = HomeOptions.widths(for: family)
    SettingRow(control: .paperWidth, home: home) {
      ValuePicker(title: L("Paper width"), selection: choice, unknown: "—",
                  items: widths.indices.map { ($0, widths[$0]) })
    }
  }
}

private struct DensityRow: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  private var level: Binding<Int?> { Binding(get: { home.densityChoice }, set: { home.form.density = $0 }) }

  var body: some View {
    SettingRow(control: .density, home: home) {
      ValuePicker(title: L("Print density"), selection: level, unknown: "—",
                  items: HomeOptions.densities(for: family).map { ($0, String($0)) })
    }
  }
}

/// The address the printer answers at now, the fields that give it a new one, DHCP and Find.
private struct NetworkControls: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let current = home.value(.address) ?? (home.printer?.kind == .tcp ? home.printer?.name : nil) {
        LabeledContent(L("Current address")) { Text(verbatim: current).textSelection(.enabled).monospacedDigit() }
        Divider()
      }
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
        GridRow {
          field(L("New IP address"), $home.form.ip)
        }
        if family == .pos {
          GridRow { field(L("Subnet Mask"), $home.form.mask) }
        }
        GridRow {
          field(L("Gateway"), $home.form.gateway)
          SetButton(control: .address, label: L("Change address"), alwaysShown: true, home: home)
        }
      }
      RowResult(control: .address, home: home)
      if home.offers(.dhcp) {
        SettingRow(control: .dhcp, home: home) {
          Picker(L("DHCP"), selection: $home.form.dhcp) {
            Text(L("On")).tag(Bool?.some(true))
            Text(L("Off")).tag(Bool?.some(false))
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
      }
      Divider()
      FindPrinters(home: home)
    }
  }

  @ViewBuilder private func field(_ title: String, _ value: Binding<String>) -> some View {
    Text(verbatim: title)
    IPv4Field(value).frame(width: 170).accessibilityLabel(Text(verbatim: title))
  }
}

/// Auto Set IP's search, and a button to use what it found.
private struct FindPrinters: View {
  @ObservedObject var home: HomeModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(L("Printers on this network"))
        Spacer()
        if home.searching { ProgressView().controlSize(.small) }
        Button {
          Task { await home.find() }
        } label: {
          Label(L("Find"), systemImage: "magnifyingglass")
        }
        .disabled(home.searching)
      }
      ForEach(home.found) { device in
        HStack {
          Text(verbatim: device.ip.description).monospacedDigit()
          Text(verbatim: device.macText).foregroundStyle(.secondary).monospaced()
          Spacer()
          Button(L("Use")) { home.use(device) }
            .accessibilityLabel(L("Use") + " " + device.ip.description)
        }
      }
    }
  }
}
