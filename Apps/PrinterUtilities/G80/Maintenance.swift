import G80Core
import PrinterKit
import SwiftUI
import PrinterUtilitiesModel

struct StatisticsPanel: View {
  @EnvironmentObject var m: Model
  @State private var selected = Set<Counter>()
  @State private var bluetooth = ""
  @State private var name = ""
  @State private var reveal = false
  @State private var password = ""
  private let labels: [Counter: String] = [
    .feed: "Feed lines", .printed: "Printed lines", .cuts: "Cuts", .opened: "Head openings",
    .empty: "Paper outs",
  ]

  var body: some View {
    ScrollView {
      HStack(alignment: .top, spacing: 16) {
        VStack(spacing: 14) {
          GroupBox(L("Counters")) {
            VStack(spacing: 9) {
              ForEach(Counter.allCases.dropLast(), id: \.self) { field in
                HStack {
                  Toggle(L(labels[field]!), isOn: $selected.contains(field))
                  Spacer()
                  Text(verbatim: m.counters[field].map(String.init) ?? "—").monospacedDigit()
                    .textSelection(.enabled)
                }
              }
              Divider()
              HStack {
                Button(L("Load")) {
                  m.run { m.counters = try await Counter.parse($0.query(G80.counters, length: 30)) }
                }
                .accessibilityLabel(L("Load counters"))
                Button(L("Select all")) { selected = Set(labels.keys) }  // G120
                Spacer()
                Confirm("Clear selected counters") {
                  m.run { m.counters = try await $0.clear(selected) }
                }
              }
            }.padding(10)
          }
          GroupBox(L("Printer status")) {
            VStack(spacing: 9) {
              reading("Status", m.status?.label)
              reading("Power supply", m.status?.voltage.map { $0.formatted() + " V" })
              reading("Head temperature", m.status?.temperature.map { "\($0) °" })
              Button(L("Load status")) { m.run { m.status = try await $0.status() } }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }.padding(10)
          }
        }
        VStack(spacing: 14) {
          TestsPanel()
          GroupBox("Wi-Fi / Bluetooth") {
            VStack(spacing: 10) {
              wireless(.bluetooth, "Bluetooth name", $bluetooth)
              wireless(.name, "Wi-Fi name", $name)
              wireless(.password, "Wi-Fi password", $password)
            }.padding(10)
          }
        }
      }.padding(16)
    }.disabled(m.timing)
  }

  private func reading(_ title: String, _ value: String?) -> some View {
    HStack {
      Text(L(title))
      Spacer()
      Text(verbatim: value ?? "—").monospacedDigit().textSelection(.enabled)
    }
  }

  private func wireless(_ field: Wireless, _ title: String, _ value: Binding<String>) -> some View {
    HStack {
      Text(L(title)).frame(width: 130, alignment: .leading)
      if field == .password && !reveal {
        SecureField("", text: value).accessibilityLabel(L(title))
      } else {
        TextField("", text: value).accessibilityLabel(L(title)).disabled(field == .bluetooth)
      }
      if field == .password {
        Button {
          reveal.toggle()
        } label: {
          Image(systemName: reveal ? "eye.slash" : "eye").accessibilityLabel(
            L(reveal ? "Hide password" : "Show password"))
        }
      }
      Button(L("Load")) {
        m.run(sensitive: field == .password) { printer in
          let reply = try await printer.query(field.read, length: 24)
          value.wrappedValue = try Wireless.parse(reply).replacingOccurrences(of: "\0", with: "")
        }
      }.accessibilityLabel(L("Load") + " " + L(title))
      if field != .bluetooth {
        Confirm("Set", ask(L("Set") + " " + L(title))) {
          m.run(sensitive: field == .password) {
            try await $0.send([field.write(value.wrappedValue, encoding: m.encoding)])
          }
        }.accessibilityLabel(L("Set") + " " + L(title))
      }
    }
  }
}

// G129–G137 and factory G145, G146, G147, G148, G149, G150, G151, G152, G153
struct TestsPanel: View {
  @EnvironmentObject var m: Model
  @State private var count = ""
  @State private var jobs = Set<PrinterTest>()
  var body: some View {
    GroupBox(L("Tests")) {
      VStack(alignment: .leading, spacing: 10) {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 138), alignment: .leading)], alignment: .leading,
          spacing: 9
        ) {
          ForEach([PrinterTest.short, .long, .uniformity, .beep, .drawer], id: \.self) { test in
            Confirm(test.rawValue) { m.run { try await $0.send([test.packet]) } }
          }
        }
        HStack {
          TextField(L("Cuts"), text: $count).frame(width: 80)
          Confirm("Continuous cutting", ask(L("Cuts") + " × " + count)) {
            m.run { try await $0.cuts(count) }
          }
          .disabled(count.isEmpty)
        }
        Divider()
        HStack {
          ForEach([PrinterTest.qr, .general, .page], id: \.self) { job in
            Toggle(L(job.rawValue), isOn: $jobs.contains(job))
          }
        }
        Confirm("Command test", "Print the selected command tests?") {
          m.run { try await $0.send(PrinterTest.jobs(jobs)) }
        }.disabled(jobs.isEmpty)
      }.padding(10)
    }
  }
}

struct AdvancedPanel: View {
  @Binding var tab: Int
  @EnvironmentObject var m: Model
  @State private var prompt: LoginKind?

  var body: some View {
    ScrollView {
      HStack(alignment: .top, spacing: 16) {
        VStack(spacing: 14) {
          GroupBox(L("Factory production")) {
            VStack(alignment: .leading, spacing: 10) {
              IdentityRow()  // G154, G155
              Confirm(
                "Factory default",
                "Clear all counters, write selected settings (including a new MAC if selected) and print a long self-test?"
              ) {
                m.factoryDefault()  // G156
              }.disabled(m.admin == .locked)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
          }
          TestsPanel()
          GroupBox(L("Advanced tests")) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                ForEach([PrinterTest.sdram, .flash], id: \.self) { test in  // G138, G139
                  Confirm(test.rawValue) { m.run { try await $0.send([test.packet]) } }
                }
              }
              HStack {
                Button(L("Refresh statistics and status")) {  // G118
                  m.run { printer in
                    m.counters = try await Counter.parse(printer.query(G80.counters, length: 30))
                    m.status = try await printer.status()
                    tab = 3
                  }
                }
                Button(L("Live status")) {  // G167
                  m.run {
                    m.status = try await Status($0.query(G80.live, length: 9, probe: false))
                    tab = 3
                  }
                }
              }
              HStack {
                Confirm("Clear error count") {
                  m.run { m.counters = try await $0.clear([.errors]) }
                }  // G126
                Confirm("Clear all counters") {
                  m.run {
                    try await $0.send([G80.clearAll])
                    m.counters = [:]
                  }
                }  // G127
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
          }
        }
        VStack(spacing: 14) {
          GroupBox(L("Administrator")) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Button(L("Log in")) { prompt = .admin }.disabled(m.admin == .active)  // G022
                Button(L("SN password")) { prompt = .serial }  // G026
                Button(L("Chip locked")) { m.alert = L("The chip is locked.") }  // G164
              }
              Divider()
              HStack {
                Button(L("Import settings")) { profile(save: false) }  // G019
                Button(L("Save settings")) { profile(save: true) }  // G021
              }.disabled(m.admin == .locked)
            }.padding(10)
          }
          blackMark
        }
      }.padding(16)
    }
    .disabled(m.timing)
    .sheet(item: $prompt) { kind in Login(kind: kind) }
  }

  // G111, G112, G113, G114, G115, G116, G117. The vendor supplied no handlers.
  private var blackMark: some View {
    let fields = [
      "Maximum bill length", "Maximum mark width", "Feed after mark", "Feed and cut after mark",
    ]
    return GroupBox(L("BLine settings")) {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(fields.indices, id: \.self) { i in
          HStack {
            Button(L(fields[i])) {}.disabled(true)
            Spacer()
            TextField("", text: .constant("")).accessibilityLabel(L(fields[i])).frame(width: 80)
              .disabled(true)
            Text("mm")
          }
        }
        HStack {
          Button(L("Test feed")) {}.disabled(true)
          Button(L("Test cut")) {}.disabled(true)
          Button(L("Load BLine settings")) {}.disabled(true)
        }
      }.padding(10)
    }
  }

  private func profile(save: Bool) {
    let panel: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
    panel.nameFieldStringValue = "SettingPara.sp"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    m.perform {
      if save {
        let bytes = try m.form.profile()
        try await Task.detached { try bytes.write(to: url, options: .atomic) }.value
      } else {
        let data = try await Task.detached { try Data(contentsOf: url, options: .mappedIfSafe) }
          .value
        try m.loadProfile(data)
      }
    }
  }
}

private enum LoginKind: String, Identifiable {
  case admin = "Administrator password"
  case serial = "SN password"
  var id: String { rawValue }
}

private struct Login: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @State private var password = ""
  @FocusState private var focus: Bool
  let kind: LoginKind
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Text(L(kind.rawValue)).font(.headline)
      SecureField(L(kind.rawValue), text: $password).focused($focus)
      HStack {
        Spacer()
        Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)  // G024
        Button("OK") {  // G023
          dismiss()
          do {
            try Administrator.check(password)
            if kind == .admin { m.admin = .active }
            m.alert = L("Login successful")
          } catch { m.problem(error) }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width: 330).onAppear { focus = true }
  }
}
