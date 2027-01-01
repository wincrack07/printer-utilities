import Foundation
import PrinterKit

/// Port selected in the main window. LPT has no macOS equivalent and is omitted.
public enum POSPort: Int, CaseIterable, Sendable, Codable {
    /// Serial callout (`COM` in the original).
    case com = 1
    /// USB printer class interface.
    case usb = 2
    /// Raw TCP on port 9100.
    case net = 3
}

/// Printer model selected with the POS-58/76/80 radios. Raw values match `[Printer Set] Printer Select`.
public enum PrinterModel: Int, CaseIterable, Sendable, Codable {
    /// 58 mm printer.
    case pos58 = 0
    /// 76 mm impact printer.
    case pos76 = 1
    /// 80 mm printer.
    case pos80 = 2

    /// Caption shown on the radio.
    public var title: String {
        switch self {
        case .pos58: return "POS-58"
        case .pos76: return "POS-76"
        case .pos80: return "POS-80"
        }
    }

    /// Bundled Traditional Chinese sample for this model.
    public var traditionalSampleName: String {
        switch self {
        case .pos58: return "Traditional_58"
        case .pos76: return "Traditional_76"
        case .pos80: return "Traditional_80"
        }
    }
}

/// Serial flow control in the order of the main window combo (`ctl 1021`).
public enum POSFlowControl: Int, CaseIterable, Sendable, Codable {
    /// No handshaking.
    case none = 0
    /// XON/XOFF.
    case xonXoff = 1
    /// RTS/CTS (original default).
    case rts = 2
    /// RTS/CTS plus XON/XOFF.
    case rtsXonXoff = 3

    /// Combo caption.
    public var title: String {
        switch self {
        case .none: return "None"
        case .xonXoff: return "Xon/Xoff"
        case .rts: return "RTS"
        case .rtsXonXoff: return "RTS/XonXoff"
        }
    }

    /// The PrinterKit termios setting.
    public var serialFlow: SerialConfiguration.Flow {
        switch self {
        case .none: return .none
        case .xonXoff: return .xonXoff
        case .rts: return .rtsCTS
        case .rtsXonXoff: return .rtsCTSAndXonXoff
        }
    }
}

/// Parity choices of the Port Settings dialog (`ctl 1011`).
public enum POSParity: Int, CaseIterable, Sendable, Codable {
    /// No parity.
    case none = 0
    /// Odd parity.
    case odd = 1
    /// Even parity.
    case even = 2
    /// Mark parity (not representable by Darwin termios).
    case mark = 3
    /// Space parity (not representable by Darwin termios).
    case space = 4

    /// Combo caption.
    public var title: String { ["None", "ODD", "EVEN", "MARK", "SPACE"][rawValue] }
    /// Whether macOS can configure this parity.
    public var isSupported: Bool { self.rawValue <= 2 }
}

/// Stop-bit choices of the Port Settings dialog (`ctl 1012`).
public enum POSStopBits: Int, CaseIterable, Sendable, Codable {
    /// One stop bit.
    case one = 0
    /// One and a half (not representable by Darwin termios).
    case onePointFive = 1
    /// Two stop bits.
    case two = 2

    /// Combo caption.
    public var title: String { ["1", "1.5", "2"][rawValue] }
    /// Whether macOS can configure this setting.
    public var isSupported: Bool { self != .onePointFive }
}

/// Every option list of the original dialogs, in combo order.
public enum POSOptions {
    /// Main window baud combo (`ctl 1009`).
    public static let baudRates = [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 128000]
    /// Port Settings data bits (`ctl 1010`). Four data bits cannot be configured on macOS.
    public static let dataBits = [4, 5, 6, 7, 8]
    /// Port Settings connect timeout in seconds (`ctl 1007`).
    public static let connectTimeouts = Array(1...30)
    /// Advanced "Set Delta" (`ctl 1007`): 0…F.
    public static let deltaValues: [String] = (0..<16).map { String($0, radix: 16, uppercase: true) }
    /// Advanced P76 density (`ctl 1008`).
    public static let p76Densities = ["LIGHT", "NORMAL", "DARK"]
    /// Advanced barcode height (`ctl 1011`): item text is index + 1.
    public static let barcodeHeights = Array(1...255)
    /// Advanced P80 black sensitivity (`ctl 1009` and `ctl 1013`).
    public static let sensitivities = Array(1...24)
    /// Advanced and P80 DIP serial baud rates (`ctl 1020`).
    public static let printerBaudRates = [9600, 19200, 38400, 115200]
    /// Advanced cut-with-beep (`ctl 1021`).
    public static let onOff = ["ON", "OFF"]
    /// Advanced paper width (`ctl 1043`) in millimetres.
    public static let paperWidths = [48, 52, 56, 64, 68, 72, 76, 80]
    /// Advanced print density (`ctl 1047`), levels 1…8.
    public static let densities = Array(1...8)
    /// Advanced close-lid action (`ctl 1045`), English captions.
    public static let closeLidActions = ["Not cut paper", "Cut paper not walk the paper", "Cut paper and walk the paper"]
    /// Advanced sound-and-light alarm mode (`ctl 1049`), English captions.
    public static let alarmModes = ["OFF", "Re-cut the paper timing", "The alarm does not wait"]
    /// Advanced printer font language (`ctl 1055`), English captions.
    public static let fontLanguages = ["Chinese Simplified", "Chinese Traditional", "Korean", "Japanese"]
    /// 2D barcode error correction (`ctl 1007`).
    public static let qrErrorCorrection = ["7%", "15%", "25%", "30%"]
    /// 2D barcode module size (`ctl 1008`).
    public static let qrScales = Array(1...16)
    /// Queuing ticket copies (`ctl 1007`).
    public static let queuingCopies = [1, 2]
    /// Paper-saving compression percentages, radio order.
    public static let compressionPercents = [0, 25, 50, 75]
    /// Wi-Fi key types (`ctl 1195`).
    public static let wifiKeyTypes = ["NULL", "WEP64", "WEP128", "WPA_AES_PSK", "WPA_TKIP_PSK", "WPA_TKIP_AES_PSK",
                                      "WPA2_AES_PSK", "WPA2_TKIP", "WPA2_TKIP_AES_PSK", "WPA_WPA2_MixedMode"]
    /// Default Wi-Fi key type index (WPA2_AES_PSK).
    public static let defaultWifiKeyType = 6
    /// WIFI CMD presets (`ctl 1199`).
    public static let wifiCommands = ["AT+SIP=1,192.168.2.106", "AT+LAP=OCPP-C581,123456789,192.168.2.1", "AT+SIP=0"]
    /// Raster print widths (`ctl 1263`) with the dot count used as the minimum image width.
    public static let rasterWidths: [(title: String, dots: Int)] = [
        ("58(48mm/384dot)", 384), ("80(64mm/512dot)", 512), ("80(72mm/576dot)", 576), ("80(80mm/640dot)", 640),
    ]
}

/// One entry of the printer code page combo (`ctl 1023`), "n:(name)".
public struct PrinterCodePage: Hashable, Sendable, Identifiable {
    /// Value sent in `1F 1B 1F FF n 0A 00`.
    public let number: UInt8
    /// Original caption.
    public let title: String
    /// Unique number.
    public var id: UInt8 { number }

    /// Printer code page table in combo order.
    public static let all: [PrinterCodePage] = [
        "0:PC437(Europe)", "1:(Katakana)", "2:PC850(Multilingual)", "3:PC860(Portugal)", "4:PC863(Canadian)",
        "5:PC865(Nordic)", "6:(West Europe)", "7:(Greek)", "8:(Hebrew)", "9:(East Europe)", "10:(Iran)",
        "16:(WPC1252)", "17:PC866(Cyrillic#2)", "18:PC852(Latin2)", "19:(PC858)", "20:(IranII)", "21:(Latvian)",
        "22:(Arabic)", "23:(PT1511251)", "24:(PC747)", "25:(WPC1257)", "27:(Vietnam)", "28:(PC864)", "29:(PC1001)",
        "30:(Uigur)", "31:(Hebrew)", "32:WPC1255(Israel)", "33:WPC1256", "50:PC437(Std.Europe)", "51:(Katakana)",
        "52:PC437(Std.Europe)", "53:PC858(Mult)", "54:PC852(Latin-2)", "55:PC860(Portugu)", "56:PC861(Ice landic)",
        "57:PC863(Canadian)", "58:PC865(Nordic)", "59:PC866(Russian)", "60:PC855(Bulgarian)", "61:PC857(Turkey)",
        "62:PC862(Hebrew)", "63:PC864(Arabic)", "64:PC737(Greek)", "65:PC851(Greek)", "66:PC869(Greek)",
        "67:PC928(Greek)", "68:PC772(Lithuanian)", "69:PC774(Lithuan)", "70:PC874(Thai)", "71:WPC1252(Latin1)",
        "72:WPC1252(Latin-2)", "73:WPC1251(Cryil)", "74:PC3840(IBM-Russian)", "75:PC3841(Gost)", "76:PC3843(Polish)",
        "77:PC3844(CS2)", "78:PC3845(Hungarian)", "79:PC3846(Turkish)", "80:PC3847(Brazil-ABNT)", "81:PC3848(Barzil)",
        "82:PC1001(Arabic)", "83:PC2001(Lithuan)", "84:PC3001(Eatonian-1)", "85:PC3002(Eston-2)",
        "86:PC3011(Latvian-1)", "87:PC3012(Latv-2)", "88:PC3021(Bulgarian)", "89:PC3041(Maltese)", "255:(Thai)",
    ].map { title in
        let number = UInt8(title.prefix { $0 != ":" })!
        return PrinterCodePage(number: number, title: title)
    }
}

/// One entry of the InputBox Windows code page combo (`ctl 1022`).
public struct WindowsCodePage: Hashable, Sendable, Identifiable {
    /// Windows code page number.
    public let number: Int
    /// Original caption, e.g. "936 - Chinese Simplified(GB2312)".
    public let title: String
    /// Unique number.
    public var id: Int { number }
    /// The converter, or nil when macOS has no matching encoding.
    public var encoding: PrinterTextEncoding? { PrinterTextEncoding.windowsCodePage(number) }

    /// Every entry of the original list, including those macOS cannot convert.
    public static let all: [WindowsCodePage] = [
        "37 - IBM EBCDIC(US - Canada)", "437 - OEM United States", "500 - IBM EBCDIC(International)",
        "708 - (ASMO 708) Arabic(ASMO 708)", "720 - Arabic(DOS)", "737 - Greek(DOS)", "775 - Baltic(DOS)",
        "850 - Western European(DOS)", "852 - Central European(DOS)", "855 - OEM Cyrillic", "857 - Turkish(DOS)",
        "858 - OEM Multilingual Latin I", "860 - Portuguese(DOS)", "861 - Icelandic(DOS)", "862 - Hebrew(DOS)",
        "863 - French Canadian(DOS)", "864 - Arabic(864)", "865 - Nordic(DOS)", "866 - Cyrillic(DOS)",
        "869 - Greek, Modern(DOS)", "870 - IBM EBCDIC(Multilingual Latin - 2)", "874 - Thai(Windows)",
        "875 - IBM EBCDIC(Greek Modern)", "932 - Japanese(Shift - JIS)", "936 - Chinese Simplified(GB2312)",
        "949 - Korean", "950 - Chinese Traditional(Big5)", "1026 - IBM EBCDIC(Turkish Latin - 5)",
        "1047 - IBM Latin - 1", "1140 - IBM EBCDIC(US - Canada - Euro)", "1142 - IBM EBCDIC(Denmark - Norway - Euro)",
        "1143 - IBM EBCDIC(Finland - Sweden - Euro)", "1144 - IBM EBCDIC(Italy - Euro)",
        "1145 - IBM EBCDIC(Spain - Euro)", "1146 - IBM EBCDIC(UK - Euro)", "1147 - IBM EBCDIC(France - Euro)",
        "1148 - IBM EBCDIC(International - Euro)", "1149 - IBM EBCDIC(Icelandic - Euro)", "1200 - utf - 16 Unicode",
        "1201 - Unicode(Big - Endian)", "1250 - Central European(Windows)", "1251 - Cyrillic(Windows)",
        "1252 - Western European(Windows)", "1253 - Greek(Windows)", "1254 - Turkish(Windows)",
        "1255 - Hebrew(Windows)", "1256 - Arabic(Windows)", "1257 - Baltic(Windows)", "1258 - Vietnamese(Windows)",
        "1361 - Korean(Johab)", "10000 - Western European(Mac)", "10001 - Japanese(Mac)",
        "10002 - Chinese Traditional(Mac)", "10003 - Korean(Mac)", "10004 - Arabic(Mac)", "10005 - Hebrew(Mac)",
        "10006 - Greek(Mac)", "10007 - Cyrillic(Mac)", "10008 - Chinese Simplified(Mac)", "10010 - Romanian(Mac)",
        "10017 - Ukrainian(Mac)", "10021 - Thai(Mac)", "10029 - Central European(Mac)",
        "10079 - (Mac)Icelandic(Mac)", "10081 - (Mac)Turkish(Mac)", "10082 - (Mac)Croatian(Mac)",
        "20000 - Chinese Traditional(CNS)", "20001 - TCA Taiwan", "20002 - Chinese Traditional(Eten)",
        "20003 - IBM5550 Taiwan", "20004 - TeleText Taiwan", "20005 - Wang Taiwan", "20105 - Western European(IA5)",
        "20106 - German(IA5)", "20107 - Swedish(IA5)", "20108 - Norwegian(IA5)", "20127 - US - ASCII",
        "20261 - T.61", "20269 - ISO - 6937", "20273 - IBM EBCDIC(Germany)", "20277 - IBM EBCDIC(Denmark - Norway)",
        "20278 - IBM EBCDIC(Finland - Sweden)", "20280 - IBM EBCDIC(Italy)", "20284 - IBM EBCDIC(Spain)",
        "20285 - IBM EBCDIC(UK)", "20290 - IBM EBCDIC(Japanese katakana)", "20297 - IBM EBCDIC(France)",
        "20420 - IBM EBCDIC(Arabic)", "20423 - IBM EBCDIC(Greek)", "20424 - IBM EBCDIC(Hebrew)",
        "20833 - IBM EBCDIC(Korean Extended)", "20838 - IBM EBCDIC(Thai)", "20866 - Cyrillic(KOI8 - R)",
        "20871 - IBM EBCDIC(Icelandic)", "20880 - IBM EBCDIC(Cyrillic Russian)", "20905 - IBM EBCDIC(Turkish)",
        "20924 - IBM Latin - 1", "20932 - Japanese(JIS 0208 - 1990 and 0212 - 1990)",
        "20936 - Chinese Simplified(GB2312 - 80)", "20949 - Korean Wansung",
        "21025 - IBM EBCDIC(Cyrillic Serbian - Bulgarian)", "21866 - Cyrillic(KOI8 - U)",
        "28591 - Western European(ISO)", "28592 - Central European(ISO)", "28593 - Latin 3 (ISO)",
        "28594 - Baltic(ISO)", "28595 - Cyrillic(ISO)", "28596 - Arabic(ISO)", "28597 - Greek(ISO)",
        "28598 - Hebrew(ISO - Visual)", "28599 - Turkish(ISO)", "28603 - Estonian(ISO)", "28605 - Latin 9 (ISO)",
        "29001 - Europa", "38598 - Hebrew(ISO - Logical)", "50220 - Japanese(JIS)",
        "50221 - Japanese(JIS - Allow 1 byte Kana)", "50222 - Japanese(JIS - Allow 1 byte Kana - SO / SI)",
        "50225 - Korean(ISO)", "50227 - Chinese Simplified(ISO - 2022)", "51932 - Japanese(EUC)",
        "51936 - Chinese Simplified(EUC)", "51949 - Korean(EUC)", "52936 - Chinese Simplified(HZ)",
        "54936 - Chinese Simplified(GB18030)", "57002 - ISCII Devanagari", "57003 - ISCII Bengali",
        "57004 - ISCII Tamil", "57005 - ISCII Telugu", "57006 - ISCII Assamese", "57007 - ISCII oriya",
        "57008 - ISCII Kannada", "57009 - ISCII Malayalam", "57010 - ISCII Gujarati", "57011 - ISCII Punjabi",
        "65000 - Unicode(UTF - 7)", "65001 - Unicode(UTF - 8)", "65005 - Unicode(UTF - 32)",
        "65006 - Unicode(UTF - 32 Big - Endian)",
    ].map { title in
        WindowsCodePage(number: Int(title.prefix { $0 != " " })!, title: title)
    }

    /// Entries macOS can convert, in original order. Multi-byte and EBCDIC sets
    /// that CoreFoundation lacks are left out of the picker.
    public static var supported: [WindowsCodePage] { all.filter { $0.encoding != nil } }
}

/// Symbologies of the Advanced barcode test, in combo order (`ctl 1010`).
public enum BarcodeSymbology: Int, CaseIterable, Sendable {
    case upcA, upcE, ean13, ean8, code39, itf, codabar, code93, code128

    /// Caption of the original combo. The original misspells UPC_E as "UPC_C".
    public var title: String {
        ["UPC_A", "UPC_E", "EAN(JAN)13", "EAN(JAN)8", "CODE39", "ITF", "CODABAR", "CODE93", "CODE128"][rawValue]
    }

    /// GS k type byte (`41`…`49`).
    public var typeByte: UInt8 { UInt8(0x41 + rawValue) }

    /// Test data encoded in the symbol.
    public var testData: String {
        ["01234567890", "01234567890", "012345678901", "0123456", "0123456", "0123456789", "B1234567890B",
         "0123456789", "{B01234567"][rawValue]
    }

    /// Text line printed under the symbol, as stored in the original binary.
    public var label: String {
        ["UPC_A 012345678905", "UPC_E 01234505", "EAN(JAN)13 012345678901", "EAN(JAN)8 0123456",
         "CODE39 0123456", "ITF 0123456789", "CODABAR 0123456789", "CODE93 0123456789", "CODE128 01234567"][rawValue]
    }

    /// GS w module width: 2 for CODABAR, 3 otherwise.
    public var moduleWidth: UInt8 { self == .codabar ? 2 : 3 }
}
