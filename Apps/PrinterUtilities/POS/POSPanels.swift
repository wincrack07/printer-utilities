import AppKit
import POSTestCore
import PrinterUtilitiesModel
import UniformTypeIdentifiers

/// Open and save panels for POS Printer Test. The models do the work.
extension POSAppModel {
    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    func saveFile(as saveAs: Bool) {
        var url = filePath
        if saveAs || url == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = filePath?.lastPathComponent ?? "Untitled.txt"
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        if let url { save(to: url) }
    }

    func exportINI() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Printer.ini"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportSettings(to: url)
    }

    func sendFile() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data, .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { await send(try Data(contentsOf: url)) } catch { report(error) }
    }
}

extension AppModel {
    /// Import Printer.ini, refused while work runs or waits on the current printer.
    func importPrinterINI() {
        guard mayImportSettings() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ini") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { importSettings(try Data(contentsOf: url)) } catch { pos.report(error) }
    }
}
