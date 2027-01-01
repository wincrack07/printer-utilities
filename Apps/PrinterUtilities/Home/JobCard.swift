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

  var body: some View {
    GroupBox {
      VStack(alignment: .leading, spacing: 12) {
        content
        if home.running.contains(job) {
          ProgressView().controlSize(.small)
        } else if let message = home.messages[job] {
          MessageLine(message: message)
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
      if home.offers(.beeper) { SwitchRow(control: .beeper, home: home) }
      SwitchRow(control: .cutBeep, home: home)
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

/// A stored setting's Set button: asks first, naming the value and the printer.
private struct SetButton: View {
  let control: HomeControl
  @ObservedObject var home: HomeModel
  let request: () -> HomeRequest?

  var body: some View {
    ConfirmedPrinterButton(L("Set"), question: L(control.question)) {
      request().flatMap(home.prepare)
    } perform: { operation in
      await home.run(operation)
    }
    .accessibilityLabel(L("Set") + " · " + L(control.title))
  }
}

/// An on/off setting: the value read (G80), the choice and Set.
private struct SwitchRow: View {
  let control: HomeControl
  @ObservedObject var home: HomeModel

  private var choice: Binding<Bool?> {
    Binding(get: { home.choice(control) }, set: { home.form.switches[control] = $0 })
  }

  var body: some View {
    LabeledContent(L(control.title)) {
      HStack {
        if home.setByHardwareSwitches(control) {
          Text(L("DIP switches")).foregroundStyle(.secondary)
        } else {
          Picker(L(control.title), selection: choice) {
            Text(L("On")).tag(Bool?.some(true))
            Text(L("Off")).tag(Bool?.some(false))
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
          SetButton(control: control, home: home) { home.choice(control).map(request) }
            .disabled(home.choice(control) == nil)
        }
      }
    }
  }

  private func request(_ on: Bool) -> HomeRequest {
    switch control {
    case .beeper: return .beeper(on)
    case .cutBeep: return .cutBeep(on)
    case .chineseMode: return .chineseMode(on)
    default: return .autoCut(on)
    }
  }
}

private struct CharacterSetRow: View {
  @ObservedObject var home: HomeModel

  private var choice: Binding<HomeCharacterSet> {
    Binding(get: { home.chosenCharacterSet }, set: { home.form.characterSet = $0 })
  }

  var body: some View {
    LabeledContent(L("Character set")) {
      HStack {
        Picker(L("Character set"), selection: choice) {
          ForEach(HomeCharacterSet.all) { Text(L($0.id)).tag($0) }
        }
        .labelsHidden().fixedSize()
        SetButton(control: .characterSet, home: home) { .characterSet(home.chosenCharacterSet) }
      }
    }
    HStack {
      if home.characterSet == nil, let value = home.value(.characterSet) {
        Text(verbatim: value).foregroundStyle(.secondary)
      }
      Spacer()
      Button {
        Task { await home.send(.printSample(home.chosenCharacterSet)) }
      } label: {
        Label(L("Print sample"), systemImage: "textformat")
      }
    }
  }
}

private struct WidthRow: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  private var choice: Binding<Int> { Binding(get: { home.chosenWidth }, set: { home.form.widthIndex = $0 }) }

  var body: some View {
    let widths = HomeOptions.widths(for: family)
    LabeledContent(L("Paper width")) {
      HStack {
        Picker(L("Paper width"), selection: choice) {
          ForEach(widths.indices, id: \.self) { Text(verbatim: widths[$0]).tag($0) }
        }
        .labelsHidden().fixedSize()
        SetButton(control: .paperWidth, home: home) { .paperWidth(home.chosenWidth) }
      }
    }
  }
}

private struct DensityRow: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  private var level: Binding<Int> { Binding(get: { home.chosenDensity }, set: { home.form.density = $0 }) }

  var body: some View {
    let levels = HomeOptions.densities(for: family)
    LabeledContent(L("Print density")) {
      HStack {
        Picker(L("Print density"), selection: level) {
          ForEach(Array(levels), id: \.self) { Text(verbatim: String($0)).tag($0) }
        }
        .labelsHidden().fixedSize()
        SetButton(control: .density, home: home) { .density(home.chosenDensity) }
      }
    }
  }
}

/// The address the printer answers at, a fixed address, DHCP and Find.
private struct NetworkControls: View {
  let family: Tool
  @ObservedObject var home: HomeModel

  private var valid: Bool {
    let form = home.form
    return [form.ip, form.gateway].allSatisfy { IPv4Octets($0) != nil } && (family == .g80 || IPv4Octets(form.mask) != nil)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let current = home.value(.address) ?? (home.printer?.kind == .tcp ? home.printer?.name : nil) {
        LabeledContent(L("IP Address")) { Text(verbatim: current).textSelection(.enabled).monospacedDigit() }
      }
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
        field(L("New IP address"), $home.form.ip)
        if family == .pos { field(L("Subnet Mask"), $home.form.mask) }
        field(L("Gateway"), $home.form.gateway)
        GridRow {
          Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
          SetButton(control: .address, home: home) {
            .address(ip: home.form.ip, mask: home.form.mask, gateway: home.form.gateway)
          }
          .disabled(!valid)
        }
      }
      if home.offers(.dhcp) {
        LabeledContent(L("DHCP")) {
          HStack {
            Picker(L("DHCP"), selection: $home.form.dhcp) {
              Text(L("On")).tag(Bool?.some(true))
              Text(L("Off")).tag(Bool?.some(false))
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            SetButton(control: .dhcp, home: home) { home.form.dhcp.map(HomeRequest.dhcp) }
              .disabled(home.form.dhcp == nil)
          }
        }
      }
      Divider()
      FindPrinters(home: home)
    }
  }

  private func field(_ title: String, _ value: Binding<String>) -> some View {
    GridRow {
      Text(verbatim: title)
      IPv4Field(value).frame(width: 170).accessibilityLabel(Text(verbatim: title))
    }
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
