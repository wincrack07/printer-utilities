import Foundation
import PrinterKit
import UtilitiesCore

/// Status texts for the shared gate and auto-detection.
public enum GateText {
  public static func owner(_ owner: GateOwner) -> String {
    switch owner {
    case .g80: return L("G80 Utility")
    case .pos: return L("POS Printer Test")
    case .console: return L("Hex console")
    }
  }

  /// A request refused because another tool runs a long operation.
  public static func refusal(_ error: GateBusyError) -> String {
    if error.holder.owner == .console { return L("Disconnect the hex console first.") }
    return String(format: L("%@ is running in %@. Stop it first."), error.holder.name, owner(error.holder.owner))
  }

  /// A request queued behind another tool's operation.
  public static func waiting(_ other: GateOwner) -> String {
    String(format: L("Waiting for %@…"), owner(other))
  }

  /// PrinterKit's message, with the remedy when the printing system holds the device.
  public static func transport(_ error: TransportError) -> String { error.userMessage }

  /// The shared bar's line for a detection event.
  public static func event(_ event: USBAutoDetect.Event) -> String {
    switch event {
    case .found(let p), .attached(let p): return String(format: L("Selected %@"), p.product ?? p.detailName)
    case .returned(let p): return String(format: L("%@ is back"), p.product ?? p.detailName)
    case .listed(let p): return String(format: L("%@ connected"), p.product ?? p.detailName)
    case .removed(let p): return String(format: L("%@ was unplugged"), p.product ?? p.detailName)
    }
  }
}
