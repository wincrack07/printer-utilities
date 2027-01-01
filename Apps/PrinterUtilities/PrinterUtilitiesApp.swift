import AppKit
import POSTestCore
import PrinterKit
import SwiftUI
import UtilitiesCore
import PrinterUtilitiesModel

/// Refuses to quit while firmware is being flashed. An interrupted transfer
/// leaves the printer in its bootloader.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let app = AppModel(
    settingsURL: Launch.settingsFile ?? POSSettings.defaultURL, tool: Launch.tool,
    launchSheet: Launch.posSheet.flatMap { POSSheet.byName[$0] }, tab: Launch.tab)

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard app.g80.flashing else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = L("Wait until the firmware update finishes before quitting.")
    alert.runModal()
    return .terminateCancel
  }
}

@main
struct PrinterUtilitiesApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  private var app: AppModel { delegate.app }

  var body: some Scene {
    Window("Printer Utilities", id: "main") {
      RootView(app: app, tab: Binding(get: { app.tab }, set: { app.selectTab($0) }))
    }
    .defaultSize(width: 1300, height: 800)
    .commands {
      CommandGroup(before: .sidebar) {
        Button(L("Home")) { app.showHome() }
          .keyboardShortcut("0", modifiers: .command)
        Divider()
      }
      POSCommands(app: app)
      CommandMenu(L("G80 Utility")) {
        ForEach(G80Tabs.titles.indices, id: \.self) { i in
          Button(L(G80Tabs.titles[i])) { app.showG80Tab(i) }
          .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
        }
      }
    }

    Window("Advanced", id: "advanced") {
      AdvancedView().environmentObject(app.pos)
    }
    .defaultSize(width: 700, height: 820)

    Window("Net Monitor", id: "netmonitor") {
      NetMonitorView().environmentObject(app.pos)
    }
    .windowResizability(.contentSize)

    Settings {
      SettingsView(app: app)
    }
  }
}
