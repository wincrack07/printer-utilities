import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PrinterKit
import PrinterKitUI
import POSTestCore
import PrinterUtilitiesModel

/// Choose a bitmap, starting in the bundled samples folder.
@MainActor func chooseBitmap() -> URL? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.bmp, .png, .jpeg, .tiff, .gif]
    panel.directoryURL = POSSamples.logoSamples.first?.url.deletingLastPathComponent()
    return panel.runModal() == .OK ? panel.url : nil
}

/// Preview, file name and size line shared by the logo sheets.
struct BitmapPanel: View {
    @Binding var bitmap: POSBitmap?
    @EnvironmentObject private var model: POSAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Open Bitmap…") { if let url = chooseBitmap() { load(url) } }
                Menu("Samples") {
                    ForEach(POSSamples.logoSamples, id: \.name) { sample in
                        Button(sample.name) { load(sample.url) }
                    }
                }
                .fixedSize()
                Spacer()
            }
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor))
                if let cg = bitmap?.bitmap.makeCGImage() {
                    Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit().padding(8)
                }
            }
            .frame(height: 180)
            .accessibilityLabel(Text("Preview"))
            if let bitmap {
                Text(verbatim: String(format: L("%@  Width: %lld  Height: %lld  Size: %lld bytes"),
                                      bitmap.url?.lastPathComponent ?? "", Int64(bitmap.width), Int64(bitmap.height),
                                      Int64(bitmap.reportedSize)))
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func load(_ url: URL) {
        do { bitmap = try POSBitmap.load(contentsOf: url) } catch { model.report(error) }
    }
}

struct ScalePicker: View {
    @Binding var scale: LogoScale
    var body: some View {
        Picker("Size", selection: $scale) {
            Text("Normal").tag(LogoScale.normal)
            Text("Double Width").tag(LogoScale.doubleWidth)
            Text("Double Height").tag(LogoScale.doubleHeight)
            Text("Double Width and Height").tag(LogoScale.doubleBoth)
        }
        .pickerStyle(.radioGroup).horizontalRadioGroupLayout()
    }
}

// MARK: - FS q / FS p (dialog 141)

struct NVLogoSheet: View {
    @Environment(\.printerDestinationPin) private var pin
    @Environment(\.printerDestination) private var destination
    @EnvironmentObject private var model: POSAppModel
    @State private var bitmap: POSBitmap?
    @State private var scale: LogoScale = .normal
    @State private var cut = false
    @State private var multi = false

    var body: some View {
        SheetFrame(title: "NV Logo (1C 70)", width: 600) {
            BitmapPanel(bitmap: $bitmap)
            ScalePicker(scale: $scale)
            Toggle("Cut After Print", isOn: $cut)
            HStack {
                ConfirmedPrinterButton(L("Download"), question: L("Store this bitmap as NV logo 1, replacing the current logo?")) {
                    guard let bitmap else { return model.report(POSError.noBitmap) }
                    await model.send(success: L("Download successful")) { try POSLogo.fsqDownload(bitmap.bitmap) }
                }
                Button("Print") { Task { await model.send(POSLogo.fspPrint(scale: scale, cut: cut)) } }
                ConfirmedPrinterButton(L("Clear"), question: L("Replace NV logo 1 with a blank logo?")) {
                    await model.send(POSLogo.fsqClear, success: L("Clear success!"))
                }
                Spacer()
                Button("Multiple Logos…") { multi = true }
            }
        }
        .sheet(isPresented: $multi) {
            MultiLogoSheet()
                .environment(\.printerDestination, destination)
                .environment(\.printerDestinationPin, pin)
        }
    }
}

// MARK: - GS 8 L / GS ( L (dialog 197)

struct NVLogo2Sheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var bitmap: POSBitmap?
    @State private var scale: LogoScale = .normal
    @State private var cut = false
    @State private var kc1 = 32
    @State private var kc2 = 32

    var body: some View {
        SheetFrame(title: "NV Logo (1D 28)", width: 600) {
            BitmapPanel(bitmap: $bitmap)
            HStack(spacing: 16) {
                LabeledContent("kc1") {
                    TextField("kc1", value: $kc1, format: .number).labelsHidden().frame(width: 60)
                }
                LabeledContent("kc2") {
                    TextField("kc2", value: $kc2, format: .number).labelsHidden().frame(width: 60)
                }
                Toggle("Standard Length (k+11)", isOn: $model.settings.gs8LStandardLength)
            }
            ScalePicker(scale: $scale)
            Toggle("Cut After Print", isOn: $cut)
            HStack {
                ConfirmedPrinterButton(L("Download"), question: L("Store this bitmap in NV graphics memory under kc1/kc2?"),
                                       detail: keys) {
                    guard let bitmap else { return model.report(POSError.noBitmap) }
                    await model.send(success: L("Download successful")) {
                        [POSStep(try POSLogo.gs8LDownload(bitmap.bitmap, kc1: kc1, kc2: UInt8(clamping: kc2),
                                                           standardLength: model.settings.gs8LStandardLength))]
                    }
                }
                Button("Print") {
                    Task {
                        await model.send(success: L("Print bitmap command sent")) {
                            try POSLogo.gsLPrint(kc1: kc1, kc2: UInt8(clamping: kc2), scale: scale, cut: cut).steps
                        }
                    }
                }
                ConfirmedPrinterButton(L("Clear"), question: L("Delete the NV graphic stored under kc1/kc2?"), detail: keys) {
                    await model.send(success: L("Clear success!")) { [POSStep(try POSLogo.gsLClear(kc1: kc1, kc2: UInt8(clamping: kc2)))] }
                }
                ConfirmedPrinterButton(L("Clear All"), question: L("Delete every NV graphic stored in the printer?")) {
                    await model.send(POSLogo.gsLClearAll, success: L("Clear success!"))
                }
            }
        }
    }
}

extension NVLogo2Sheet {
    /// The key codes the command uses.
    fileprivate var keys: String { "kc1 \(kc1) · kc2 \(kc2)" }
}

// MARK: - Multiple NV logos (dialog 203)

struct MultiLogoSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var paths = [String](repeating: "", count: 6)

    var body: some View {
        SheetFrame(title: "Multiple NV Logos", width: 600) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    GridRow {
                        Text(verbatim: "\(i + 1)").monospacedDigit()
                        TextField(String(format: L("Bitmap %lld"), Int64(i + 1)), text: $paths[i]).labelsHidden()
                        Button {
                            if let url = chooseBitmap() { paths[i] = url.path }
                        } label: { Text(verbatim: "…") }
                        .accessibilityLabel(Text(String(format: L("Choose bitmap %lld"), Int64(i + 1))))
                    }
                }
            }
            HStack {
                Spacer()
                ConfirmedPrinterButton(L("Download"), question: L("Store these bitmaps as NV logos 1…n, replacing the current logos?")) {
                    await model.send(success: L("Download successful")) {
                        let chosen = paths.filter { !$0.isEmpty }
                        guard !chosen.isEmpty else { throw POSError.noPictures }
                        let images = try chosen.map { path -> MonoBitmap in
                            guard FileManager.default.fileExists(atPath: path) else { throw POSError.fileMissing(path) }
                            return try POSBitmap.load(contentsOf: URL(fileURLWithPath: path)).bitmap
                        }
                        return try POSLogo.fsqMultiDownload(images)
                    }
                }
            }
        }
    }
}

// MARK: - GS v 0 raster (dialog 205)

struct RasterSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var bitmap: POSBitmap?
    @State private var widthIndex = 0

    var body: some View {
        SheetFrame(title: "Raster Print (1D 76)", width: 600) {
            BitmapPanel(bitmap: $bitmap)
            HStack {
                Picker("Print Width", selection: $widthIndex) {
                    ForEach(POSOptions.rasterWidths.indices, id: \.self) { Text(verbatim: POSOptions.rasterWidths[$0].title).tag($0) }
                }
                .fixedSize()
                Spacer()
                Button("Print") {
                    Task {
                        await model.send {
                            guard let bitmap else { throw POSError.noBitmap }
                            return [POSStep(try POSLogo.rasterPrint(bitmap.bitmap, minimumWidth: POSOptions.rasterWidths[widthIndex].dots))]
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - 2D barcode (dialog 182)

struct QRSheet: View {
    @EnvironmentObject private var model: POSAppModel
    @State private var qr = QRTest()
    @State private var preview: MonoBitmap?

    var body: some View {
        SheetFrame(title: "2D Barcode", width: 600) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Error Correction", selection: $qr.eccIndex) {
                        ForEach(0..<4, id: \.self) { Text(verbatim: POSOptions.qrErrorCorrection[$0]).tag($0) }
                    }
                    Picker("Module Size", selection: $qr.scale) {
                        ForEach(POSOptions.qrScales, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    TextEditor(text: $qr.text)
                        .frame(height: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        .accessibilityLabel(Text("Data"))
                    Toggle("Cut", isOn: $qr.cut)
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white)
                    if let cg = preview?.makeCGImage() {
                        Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit().padding(6)
                    }
                }
                .frame(width: 200, height: 200)
                .accessibilityLabel(Text("Preview"))
            }
            HStack {
                Button("Clear") { qr.text = "" }
                Button("Generate") { generate() }
                Spacer()
                Button("Send") { Task { await model.send { try qr.commands(encoding: model.encoding).steps } } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            let stored = model.settings.qrTest
            qr.eccIndex = stored.eccIndex
            qr.scale = stored.scale
            generate()
        }
        .onChange(of: qr.text) { _ in generate() }
        .onChange(of: qr.eccIndex) { _ in generate() }
        .onChange(of: qr.scale) { _ in generate() }
    }

    private func generate() {
        model.settings.storeQR(qr)
        preview = qr.text.isEmpty ? nil : try? qr.preview(encoding: model.encoding)
    }
}
