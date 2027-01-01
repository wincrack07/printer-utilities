import G80Core
import PrinterKit
import PrinterKitUI
import SwiftUI
import UniformTypeIdentifiers
import UtilitiesCore
import PrinterUtilitiesModel

struct GalleryPanel: View {
  @EnvironmentObject var m: Model
  @State private var images: [MonoBitmap] = []
  @State private var number = "1"
  @State private var scale = 0
  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Button(L("Add images")) { append() }
        Button(L("Clear gallery")) { images = [] }.disabled(images.isEmpty)  // G106
        Spacer()
        LabeledContent(L("Images"), value: String(images.count)).fixedSize()
        Spacer()
        Confirm("Download logos", "Replace the printer’s stored logos?") {
          m.run { printer in
            let gallery = images
            let bytes = try await Task.detached { try G80.logos(gallery) }.value
            try await printer.send([bytes])
            m.alert = L("Wait for the red light before using the printer.")
          }
        }.disabled(images.isEmpty)
        Confirm("Erase logos", "Erase the printer’s stored logos?") {
          m.run { try await $0.send([G80.clearLogo]) }
        }
      }
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 18) {
          ForEach(images.indices, id: \.self) { i in
            let bitmap = images[i]
            VStack {
              if let image = bitmap.makeCGImage() {
                Image(decorative: image, scale: 1).resizable().interpolation(.none)
                  .frame(
                    width: bitmap.width > bitmap.height ? 200 : 100,
                    height: bitmap.height > bitmap.width ? 200 : 100)
              }
              Text(verbatim: "#\(i+1)").monospacedDigit()
            }
          }
        }.padding(14)
      }.background(.background, in: RoundedRectangle(cornerRadius: 6))
      HStack {
        Text(L("Logo number"))
        TextField(L("Logo number"), text: $number).frame(width: 65)
        Picker(L("Magnification"), selection: $scale) {
          ForEach(["1×", "2× width", "2× height", "2×"].indices, id: \.self) { i in
            Text(L(["1×", "2× width", "2× height", "2×"][i])).tag(i)
          }
        }.pickerStyle(.segmented).labelsHidden()
        Confirm("Print logo") {
          m.run { try await $0.send([G80.printLogo(number, scale: scale)], skipUSBProbe: true) }
        }
      }
    }.padding(16).disabled(m.timing)
  }

  private func append() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.bmp, .jpeg, .gif, .png, .tiff]
    panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    let urls = panel.urls
    m.perform {
      guard images.count + urls.count <= 255 else { throw G80Error.gallery }
      let added = try await Task.detached { try urls.map(G80.logo) }.value
      try Task.checkCancellation()
      images.append(contentsOf: added)
    }
  }
}

struct FirmwarePanel: View {
  @EnvironmentObject var m: Model
  let active: Bool
  @State private var generation = 0
  @State private var device: HIDPrinter?
  @State private var file: URL?
  @State private var image: Firmware?
  @State private var parsing = ""
  @State private var writing = ""
  @State private var parsed = 0.0
  @State private var sent = 0.0
  @State private var parseStart: Date?
  @State private var flashStart: Date?
  @State private var parseTime = 0
  @State private var flashTime = 0

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        HStack {
          Label(
            device?.product ?? L(device == nil ? "Device disconnected" : "Device connected"),
            systemImage: "cable.connector")
          Spacer()
          Button(L("Reconnect")) {  // G158
            generation += 1
            invalidate()
            device = nil
          }
        }
        HStack {
          Text(verbatim: file?.path ?? "—").lineLimit(1).truncationMode(.middle).textSelection(
            .enabled)
          Spacer()
          Button(L("Open file")) { open() }.disabled(device == nil)
        }
        if let image {  // G162, G163
          HStack {
            LabeledContent(L("File size"), value: "\(image.bytes.count) B")
            Divider()
            LabeledContent(L("Flash address"), value: String(format: "0x%08X", Firmware.address))
          }
        }
        progress("Parse data", parsing, parsed, parseStart, parseTime)
        progress("Download data", writing, sent, flashStart, flashTime)
        HStack {
          Spacer()
          ConfirmedPrinterButton(
            L("Flash firmware"), question: L("Erase application memory and flash this firmware?")
          ) {
            // The bootloader and the image are fixed when the alert opens.
            guard let device, let image else { return nil }
            return PrinterOperation(detail: flashDetail, destination: device.product ?? L("Device connected")) {
              flash(image, to: device)
            }
          }
          .buttonStyle(.borderedProminent).disabled(device == nil || image == nil)
        }
      }.padding(22)
    }.disabled(m.timing)
      .task(id: active ? generation : -1) {  // G157
        guard active else { return }
        while !Task.isCancelled {
          let devices = await HIDTransport.discover()
          guard !Task.isCancelled else { return }
          if !m.flashing {
            let current = devices.count == 1 ? devices.first : nil
            if current != device {
              invalidate()
              device = current
            }
          }
          do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
      }
  }

  /// File name and size; a BIN file has no records or checksums to validate.
  private var flashDetail: String? {
    guard let file, let image else { return nil }
    let line = String(format: L("%@ · %lld bytes"), file.lastPathComponent, Int64(image.bytes.count))
    return image.startAddress == nil ? line + "\n" + L("A .bin file cannot be validated.") : line
  }

  private func progress(
    _ title: String, _ status: String, _ fraction: Double, _ start: Date?, _ elapsed: Int
  ) -> some View {
    GroupBox(L(title)) {
      VStack(spacing: 10) {
        ProgressView(value: fraction).accessibilityLabel(L(title))
        HStack {
          Text(L(status))
          Spacer()
          Text(fraction, format: .percent.precision(.fractionLength(0)))
          TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = start.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? elapsed
            Text(verbatim: "\(seconds) s").monospacedDigit().frame(width: 74, alignment: .trailing)
          }
        }
      }.padding(12)
    }
  }

  private func invalidate() {
    file = nil
    image = nil
    parsed = 0
    sent = 0
    parsing = ""
    writing = ""
    parseTime = 0
    flashTime = 0
  }

  private func open() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["hex", "bin"].compactMap { UTType(filenameExtension: $0) }
    guard panel.runModal() == .OK, let url = panel.url, let original = device else { return }
    invalidate()
    m.perform {
      file = url
      let start = Date()
      parseStart = start
      parsing = "Parsing"
      defer {
        parseStart = nil
        parseTime = Int(Date().timeIntervalSince(start))
      }
      do {
        let loaded = try await Task.detached {
          let data = try Data(contentsOf: url)
          if url.pathExtension.lowercased() == "bin" { return try Firmware(binary: data) }
          guard let text = String(data: data, encoding: .utf8) else { throw G80Error.firmware }
          return try Firmware(hex: text) { value in
            Task { @MainActor in if parseStart == start { parsed = value } }
          }
        }.value
        try Task.checkCancellation()
        guard device == original, file == url else { throw G80Error.target }
        image = loaded
        parsed = 1
        parsing = "Parse completed"
      } catch {
        parsing = "Failed"
        throw error
      }
    }
  }

  private func flash(_ firmware: Firmware, to device: HIDPrinter) {
    // Model.flash checks again that this bootloader is the only one present.
    let start = Date()
    let accepted = m.flash(firmware, to: device, progress: { phase in update(phase) }) { succeeded in
      flashStart = nil
      flashTime = Int(Date().timeIntervalSince(start))
      image = nil
      if !succeeded { writing = "Failed" }
    }
    if accepted { flashStart = start }
  }

  @MainActor private func update(_ phase: Updater.Phase) {
    switch phase {
    case .options: writing = "Reading chip options"
    case .erasing: writing = "Erasing memory"
    case .sending(let value):
      writing = "Sending data"
      sent = value
    case .finished: writing = "Upgrade completed"
    }
  }
}
