import AppKit
import SwiftUI
import PrinterUtilitiesModel

/// Settings (⌘,): the interface language. macOS reads it at launch, so a change offers
/// Relaunch instead of asking the user to open System Settings.
struct SettingsView: View {
  @ObservedObject var app: AppModel
  @State private var choice = LanguagePreference().choice

  private var needsRelaunch: Bool {
    LanguagePreference.needsRelaunch(
      choice, running: Bundle.main.preferredLocalizations.first ?? "en",
      system: LanguagePreference.systemLanguages, available: Bundle.main.localizations)
  }

  var body: some View {
    Form {
      Picker(L("Language"), selection: $choice) {
        ForEach(AppLanguage.allCases) { Text(L($0.title)).tag($0) }
      }
      .onChange(of: choice) { _, value in LanguagePreference().choice = value }
      if needsRelaunch {
        HStack {
          Spacer()
          Button(L("Relaunch"), action: relaunch)
            .buttonStyle(.borderedProminent)
            .disabled(app.g80.flashing)
        }
      }
    }
    .formStyle(.grouped)
    .frame(width: 380)
    .fixedSize(horizontal: false, vertical: true)
  }

  /// Open a new copy once this one has quit, then quit. Quitting is refused while firmware
  /// is flashing, and so is this button.
  private func relaunch() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", "relaunch",
      String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
    ]
    do { try process.run() } catch { return }
    NSApp.terminate(nil)
  }
}
