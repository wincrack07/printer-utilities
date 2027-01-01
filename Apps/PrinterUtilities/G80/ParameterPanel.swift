import G80Core
import PrinterKitUI
import SwiftUI
import PrinterUtilitiesModel

struct Options: View {
  let label: String
  let options: [String]
  @Binding var index: Int
  var body: some View {
    Picker(L(label), selection: $index) {
      Text("—").tag(-1)
      ForEach(options.indices, id: \.self) { i in Text(verbatim: L(options[i])).tag(i) }
    }.labelsHidden().frame(maxWidth: .infinity, alignment: .trailing).accessibilityLabel(L(label))
  }
}

struct ParameterPanel: View {
  @EnvironmentObject var m: Model
  private let groups: [(String, [Parameter])] = [
    ("Communication", [.ip, .gateway, .mac, .disconnect, .clients, .speed, .dhcp, .usb, .fixed]),
    (
      "Print settings",
      [
        .direction, .motor, .acceleration, .printSpeed, .density, .reprint, .width, .headCut,
        .offset, .macDisplay, .qr, .logo,
      ]
    ),
    ("Character sets", [.page, .language, .fontB, .custom]),
  ]

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Button(L("Select all")) { m.form.selected = Parameter.selectable }
        Button(L("Clear selection")) { m.form.selected = [] }
        Spacer()
        Button(L("Read selected")) { m.readSelected() }.disabled(m.form.selected.isEmpty && !m.form.includes(.bits))
        Confirm(
          "Write selected",
          m.form.selected.contains(.mac)
            ? "Write selected settings and generate a new MAC address?"
            : "Write selected settings, including any software DIP baud change?"
        ) {
          m.writeSelected()
        }.disabled(!m.canWriteSelected)
      }
      ScrollView {
        HStack(alignment: .top, spacing: 16) {
          VStack(spacing: 14) {
            group(0)
            group(2)
            beep
          }
          VStack(spacing: 14) {
            group(1)
            switches
          }
        }.padding(.trailing, 5)
      }
    }.padding(16).disabled(m.admin == .locked || m.timing)
  }

  private func group(_ id: Int) -> some View {
    GroupBox(L(groups[id].0)) {
      VStack(spacing: 8) {
        ForEach(groups[id].1, id: \.self) { field in row(field) }
        if id == 2 {
          Confirm("Print code page", "Print the character grid and cut?") {
            m.run { printer in
              guard let i = m.form.indices[.page], CodePage.all.indices.contains(i) else {
                throw G80Error.invalid
              }
              try await printer.send(
                [CodePage.all[i].printJob(encoding: m.encoding)], skipUSBProbe: true)
            }
          }.frame(maxWidth: .infinity, alignment: .trailing)
        }
      }.padding(8)
    }
  }

  private func row(_ field: Parameter) -> some View {
    HStack {
      Toggle(L(field.label), isOn: $m.form.selected.contains(field)).frame(
        width: 183, alignment: .leading)
      switch field {
      case .ip: IPv4Field($m.form.ip).accessibilityLabel("IP")
      case .gateway: IPv4Field($m.form.gateway).accessibilityLabel(L("Gateway"))
      case .mac: TextField("MAC", text: $m.form.mac).disabled(true)
      default:
        Options(
          label: field.label, options: field.options,
          index: Binding(
            get: { m.form.indices[field] ?? -1 }, set: { m.form.indices[field] = $0 }))
      }
      setter(field)
    }
  }

  private func setter(_ field: Parameter, label: String? = nil) -> some View {
    let key = label ?? field.label
    return Confirm(
      "Set", field == .mac ? "Generate and write a new MAC address?" : ask(L("Set") + " " + L(key)),
      detail: value(field)
    ) {
      m.write(field)
    }
    .accessibilityLabel(L("Set") + " " + L(key))
  }

  /// The value a row's Set writes, for its confirmation.
  private func value(_ field: Parameter) -> String? {
    switch field {
    case .ip: return m.form.ip
    case .gateway: return m.form.gateway
    case .mac: return nil
    case .beep:
      let beep = m.form.beep
      let number = { (value: Int) in value < 0 ? "—" : String(value) }
      return [beep.enabled < 0 ? "—" : L(["Off", "On"][beep.enabled]), number(beep.duration), number(beep.count)]
        .joined(separator: " · ")
    case .bits: return m.form.dip.baud < 0 ? nil : String(DIP.bauds[m.form.dip.baud])
    default:
      guard let index = m.form.indices[field], field.options.indices.contains(index) else { return nil }
      return L(field.options[index])
    }
  }

  // G076, G077, G078
  private var beep: some View {
    GroupBox {
      VStack {
        beepRow("Enable beep", ["Off", "On"], $m.form.beep.enabled)
        beepValue("Duration", $m.form.beep.duration)
        beepValue("Beep count", $m.form.beep.count)
      }.padding(8)
    } label: {
      Toggle(L("Cut beep"), isOn: $m.form.selected.contains(.beep))
    }
  }

  /// Values 1…10. A printer may report 0, which is offered only then and written as 1.
  private func beepValue(_ label: String, _ value: Binding<Int>) -> some View {
    let low = value.wrappedValue == 0 ? 0 : 1
    return beepRow(
      label, (low...10).map(String.init),
      Binding(
        get: { value.wrappedValue < 0 ? -1 : value.wrappedValue - low },
        set: { value.wrappedValue = $0 < 0 ? -1 : $0 + low }))
  }

  private func beepRow(_ label: String, _ options: [String], _ selection: Binding<Int>) -> some View
  {
    HStack {
      Text(L(label)).frame(width: 183, alignment: .leading)
      Options(label: label, options: options, index: selection)
      setter(.beep, label: label)
    }
  }

  // G096, G097, G098, G099, G100, G101, G102, G103
  private let bits = [
    ("Cutter", "Enabled", "Disabled"), ("Beeper", "Disabled", "Enabled"),
    ("Density", "Normal", "Dark"), ("Prohibit Chinese", "No", "Yes"),
    ("Characters", "48", "42"), ("Drawer", "Open only", "Open and cut"),
  ]
  private var switches: some View {
    GroupBox(L("DIP switches")) {
      VStack {
        row(.dip)
        Divider()
        VStack {
          ForEach(bits.indices, id: \.self) { i in
            let item = bits[i]
            let mask: UInt8 = 1 << i
            let checked = m.form.dip.checked & mask != 0
            Toggle(
              isOn: Binding(
                get: { checked },
                set: { value in
                  if value { m.form.dip.checked |= mask } else { m.form.dip.checked &= ~mask }
                })
            ) {
              HStack {
                Text(L(item.0))
                Spacer()
                Text(L(checked ? item.2 : item.1))
              }
            }
          }
          HStack {
            Text(L("Baud"))
            Options(label: "Baud", options: DIP.bauds.map(String.init), index: $m.form.dip.baud)
            Confirm("Set DIP", "Change the software switches and printer baud?", detail: value(.bits)) { m.write(.bits) }
              .disabled(!m.form.dipWritable)
          }
        }.disabled(m.form.indices[.dip] == 1)
      }.padding(8)
    }
  }
}
