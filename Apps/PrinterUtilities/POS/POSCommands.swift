import SwiftUI
import PrinterKit
import POSTestCore
import UtilitiesCore
import PrinterUtilitiesModel

/// POS Printer Test's File and Printer menus. Each command shows the POS tool first,
/// so nothing changes in a hidden editor.
struct POSCommands: Commands {
    @ObservedObject var app: AppModel
    @Environment(\.openWindow) private var openWindow

    private var model: POSAppModel { app.pos }

    private func show(_ action: () -> Void) {
        guard app.choose(.pos) else { return }
        action()
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New") { show { model.newFile() } }.keyboardShortcut("n")
            Button("Open…") { show { model.openFile() } }.keyboardShortcut("o")
            Divider()
            Button("Close") { show { model.closeFile() } }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { show { model.saveFile(as: false) } }.keyboardShortcut("s")
            Button("Save As…") { show { model.saveFile(as: true) } }.keyboardShortcut("s", modifiers: [.command, .shift])
            Divider()
            Button("Import Printer.ini…") { show { app.importPrinterINI() } }.disabled(app.targetLocked)
            Button("Export Printer.ini…") { show { model.exportINI() } }
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { show { Task { await model.printContent() } } }.keyboardShortcut("p")
        }
        CommandMenu("POS Printer Test") {
            Button("Port Settings…") { show { model.mainSheet = .portSettings } }
            Button("Black Mark…") { show { model.mainSheet = .blackMark80 } }
            Button("Net Settings…") { show { model.mainSheet = .netSettings } }
            Button("Logo Download…") { show { model.mainSheet = .nvLogo } }.keyboardShortcut("l")
            Divider()
            Button("Advanced…") { show { openWindow(id: "advanced") } }
            Button("Net Monitor") { show { openWindow(id: "netmonitor") } }
        }
    }
}
