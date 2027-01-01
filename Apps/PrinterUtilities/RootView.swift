import AppKit
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import SwiftUI
import UtilitiesCore
import PrinterUtilitiesModel

/// The main window: tool list in the sidebar, then the shared connection bar, the selected
/// tool and the shared hex console. The sidebar leaves the toolbar to G80's tabs.
struct RootView: View {
  @ObservedObject var app: AppModel
  @Binding var tab: Int
  @State private var console = Launch.console ?? UserDefaults.standard.bool(forKey: "showConsole")
  @Environment(\.scenePhase) private var phase

  private var tool: Binding<Tool?> {
    Binding(get: { app.detect.tool }, set: { if let tool = $0 { app.choose(tool) } })
  }

  var body: some View {
    NavigationSplitView {
      List(selection: tool) {
        Label(L("G80 Utility"), systemImage: "wrench.and.screwdriver").tag(Tool.g80)
        Label(L("POS Printer Test"), systemImage: "printer").tag(Tool.pos)
          .disabled(app.g80.flashing)
      }
      .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 240)
    } detail: {
      VStack(spacing: 12) {
        SharedConnectionBar(app: app, console: $console)
        Divider()
        switch app.detect.tool {
        case .g80:
          G80Workspace(connection: app.connection, tab: $tab, compact: console).environmentObject(app.g80)
        case .pos:
          MainView(compact: console).environmentObject(app.pos)
        }
        if console { ConsolePanel(app: app, tool: app.detect.tool) }
      }
      .padding(16)
      .frame(minWidth: 1010, minHeight: console ? 780 : 640)
      .environment(\.printerDestination, app.destinationName)
      .environment(\.printerDestinationPin) { [app] in app.destinationPin() }
    }
    .navigationTitle(app.detect.tool == .g80 ? L("G80 Utility") : L("POS Printer Test"))
    .background(WindowCloseGuard(blocked: app.g80.flashing))
    .onAppear { app.windowOpened() }
    .onChange(of: phase) { _, state in app.windowActivityChanged(active: state == .active) }
    .onChange(of: console) { _, value in
      if Launch.console == nil { UserDefaults.standard.set(value, forKey: "showConsole") }
    }
    .onDisappear { app.windowClosed() }
  }
}

/// Names the shared bar's printer in every confirmation inside `content`.
struct DestinationScope<Content: View>: View {
  @ObservedObject var app: AppModel
  @ViewBuilder var content: Content

  var body: some View {
    content.environment(\.printerDestination, app.destinationName)
      .environment(\.printerDestinationPin) { [app] in app.destinationPin() }
  }
}

/// Firmware flashing must not be interrupted: closing the window is refused like quitting.
/// The close button is disabled and a close request (⌘W, menu) shows the same alert.
struct WindowCloseGuard: NSViewRepresentable {
  let blocked: Bool

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async { context.coordinator.attach(to: view.window, blocked: blocked) }
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {
    let blocked = blocked
    DispatchQueue.main.async { context.coordinator.attach(to: view.window, blocked: blocked) }
  }

  @MainActor final class Coordinator: NSObject, NSWindowDelegate {
    private weak var window: NSWindow?
    private weak var original: NSWindowDelegate?
    private var blocked = false

    func attach(to window: NSWindow?, blocked: Bool) {
      guard let window else { return }
      self.blocked = blocked
      if window.delegate !== self {
        original = window.delegate
        window.delegate = self
      }
      self.window = window
      window.standardWindowButton(.closeButton)?.isEnabled = !blocked
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
      if blocked {
        let alert = NSAlert()
        alert.messageText = L("Wait until the firmware update finishes before closing the window.")
        alert.beginSheetModal(for: sender)
        return false
      }
      return original?.windowShouldClose?(sender) ?? true
    }

    // Everything else goes to SwiftUI's own delegate.
    override func responds(to selector: Selector!) -> Bool {
      super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
      original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
  }
}
