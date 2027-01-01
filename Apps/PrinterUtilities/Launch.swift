import Foundation
import UtilitiesCore
import PrinterUtilitiesModel

/// Review launch arguments, read only from the argument domain and never saved. None sends bytes.
///
/// - `-tool g80|pos` shows a tool and counts as a manual choice, so detection keeps it.
/// - `-tab 0…5` selects a G80 tab. `-console YES` opens the hex console.
/// - `-POSOpenSheet name` opens a POS sheet (see `POSSheet.byName`) and shows the POS tool.
/// - `-POSOpenWindow advanced|netmonitor` opens a POS window.
/// - `-settingsFile path` reads and writes that Printer.ini instead of the one in Application
///   Support, so screenshot runs leave the user's settings alone.
enum Launch {
  private static let arguments = UserDefaults.standard.volatileDomain(
    forName: UserDefaults.argumentDomain)
  static var tool: Tool? {
    if let name = arguments["tool"] as? String { return Tool(rawValue: name) }
    return posSheet != nil || posWindow != nil ? .pos : nil
  }
  static var tab: Int {
    (arguments["tab"] as? String).flatMap(Int.init).map { min(max($0, 0), 5) } ?? 0
  }
  static var console: Bool? { (arguments["console"] as? String).map { $0 == "YES" } }
  static var posSheet: String? { arguments["POSOpenSheet"] as? String }
  static var posWindow: String? { arguments["POSOpenWindow"] as? String }
  static var settingsFile: URL? {
    (arguments["settingsFile"] as? String).map { URL(fileURLWithPath: $0) }
  }
}
