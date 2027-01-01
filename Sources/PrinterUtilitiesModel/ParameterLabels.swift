import G80Core

extension Parameter {
  /// English key for the parameter's row title.
  public var label: String {
    switch self {
    case .ip: "IP"
    case .gateway: "Gateway"
    case .mac: "MAC"
    case .disconnect: "Disconnect time"
    case .clients: "Clients"
    case .speed: "Network speed"
    case .dhcp: "DHCP"
    case .usb: "USB mode"
    case .fixed: "USB port"
    case .page: "Code page"
    case .language: "Printer language"
    case .fontB: "Font B"
    case .custom: "Custom font"
    case .direction: "Feed direction"
    case .motor: "Motor control"
    case .acceleration: "Acceleration"
    case .printSpeed: "Print speed"
    case .density: "Density"
    case .reprint: "Paper-out reprint"
    case .width: "Paper width"
    case .headCut: "Head-close cut"
    case .offset: "Vertical offset"
    case .macDisplay: "MAC format"
    case .qr: "QR code"
    case .logo: "Test page logo"
    case .dip: "DIP mode"
    case .bits: "Software DIP"
    case .beep: "Cut beep"
    }
  }
}
