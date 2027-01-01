import POSTestCore
import PrinterKit
import PrinterKitUI
import SwiftUI
import UtilitiesCore
import PrinterUtilitiesModel

/// Home: the printer the bar selects, then one card per everyday job. The logic lives in
/// `HomeModel` (PrinterUtilitiesModel); these views only lay it out.
struct HomeView: View {
  @ObservedObject var app: AppModel
  @ObservedObject var home: HomeModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        PrinterHeader(home: home)
        if let family = home.family, home.printer != nil {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 16, alignment: .top)],
                    alignment: .leading, spacing: 16) {
            ForEach(home.jobs, id: \.self) { job in
              JobCard(job: job, family: family, home: home)
            }
          }
        }
      }
      .padding(2)
    }
  }
}

/// The selected printer: name, connection and command set, with Read and Check.
private struct PrinterHeader: View {
  @ObservedObject var home: HomeModel

  var body: some View {
    GroupBox {
      VStack(alignment: .leading, spacing: 10) {
        if let printer = home.printer {
          HStack(alignment: .center, spacing: 14) {
            Image(systemName: "printer.fill").font(.system(size: 30)).foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
              Text(verbatim: printer.name).font(.title2.weight(.semibold)).textSelection(.enabled)
              Label(connection(printer.kind), systemImage: symbol(printer.kind))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if home.family != nil { actions(printer) }
          }
          if home.family == nil { ask }
        } else {
          HStack(spacing: 14) {
            Image(systemName: "printer").font(.system(size: 30)).foregroundStyle(.tertiary)
              .accessibilityHidden(true)
            Text(L("No printer found")).font(.title2.weight(.semibold))
            Spacer()
          }
        }
        if let status = home.status { MessageLine(message: status) }
      }
      .padding(8)
    }
  }

  @ViewBuilder private func actions(_ printer: HomePrinter) -> some View {
    Picker(L("Printer type"), selection: Binding(get: { home.family ?? .pos }, set: { home.setFamily($0) })) {
      Text(L("Gainscha G80")).tag(Tool.g80)
      Text(L("Other receipt printer")).tag(Tool.pos)
    }
    .fixedSize()
    .disabled(!home.idle)
    if printer.kind == .tcp {
      Button {
        Task { await home.checkConnection() }
      } label: {
        Label(L("Check connection"), systemImage: "antenna.radiowaves.left.and.right")
      }
      .disabled(home.checking)
    }
    if home.family == .g80 {
      let read = Button {
        Task { await home.readSettings() }
      } label: {
        HStack(spacing: 6) {
          if home.reading { ProgressView().controlSize(.small) }
          Label(L("Read settings"), systemImage: "arrow.down.doc")
        }
      }
      .disabled(!home.idle)
      // The first step until the values are known; an ordinary button afterwards.
      if home.current == nil { read.buttonStyle(.borderedProminent) } else { read }
    }
  }

  /// Asked once per printer when the app cannot tell its command set.
  private var ask: some View {
    HStack(spacing: 10) {
      Text(L("What kind of printer is this?")).font(.headline)
      Button(L("Gainscha G80")) { home.setFamily(.g80) }
      Button(L("Other receipt printer")) { home.setFamily(.pos) }
        .keyboardShortcut(.defaultAction)
    }
  }

  private func connection(_ kind: TransportKind) -> String {
    switch kind {
    case .usb: return "USB"
    case .serial: return L("Serial")
    default: return L("Network")
    }
  }

  private func symbol(_ kind: TransportKind) -> String {
    switch kind {
    case .usb: return "cable.connector"
    case .serial: return "cable.connector.horizontal"
    default: return "network"
    }
  }
}

/// A result line under a card or the header.
struct MessageLine: View {
  let message: HomeMessage

  var body: some View {
    Label {
      Text(verbatim: message.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    } icon: {
      Image(systemName: message.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        .foregroundStyle(message.failed ? Color.orange : Color.green)
    }
  }
}
