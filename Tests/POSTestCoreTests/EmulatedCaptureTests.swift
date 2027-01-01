import XCTest
import PrinterKit
@testable import POSTestCore

func fixture(_ name: String, _ ext: String) throws -> URL {
    try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"), "\(name).\(ext)")
}

/// Compares every Advanced handler captured by Unicorn emulation (`emu_advanced_simple.txt`)
/// with the Swift builders. Checklist rows 14–15, 31–32, 52–57, 59–71.
final class EmulatedCaptureTests: XCTestCase {
    struct Capture {
        let label: String
        let selection: Int
        let sends: [String]
    }

    func captures() throws -> [Capture] {
        let text = try String(contentsOf: try fixture("emu_advanced_simple", "txt"), encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"^(.*) \[sel (\d+)\]: (.*)$"#)
        return text.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let m = pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            func g(_ i: Int) -> String { String(s[Range(m.range(at: i), in: s)!]) }
            return Capture(label: g(1), selection: Int(g(2))!, sends: g(3).components(separatedBy: " | "))
        }
    }

    /// Builders keyed by the capture label prefix. Nil means the capture is a known emulation artifact.
    func build(_ c: Capture) throws -> [Data]? {
        let i = c.selection
        switch c.label {
        case let l where l.hasPrefix("SetDelta"): return [try POSCommand.setDelta(i)]
        case let l where l.hasPrefix("PrintH"): return [POSCommand.printH]
        case let l where l.hasPrefix("Buzzer"): return [POSCommand.buzzer(on: i == 0)]
        case let l where l.hasPrefix("P76Density"): return [try POSCommand.p76Density(i)]
        case let l where l.hasPrefix("Sensitivity 1027 SensH=0"): return try POSCommand.sensitivity(level: i + 1, high: nil)
        // With SensH=1 the emulator's stubbed combo returned stale values for the first send;
        // only the second send (31 n) is meaningful.
        case let l where l.hasPrefix("Sensitivity 1027 SensH=1"): return nil
        case let l where l.hasPrefix("Baud"): return [try POSCommand.printerBaudRate(index: i)]
        case let l where l.hasPrefix("USB Printing"): return [POSCommand.usbMode(virtualCOM: false)]
        case let l where l.hasPrefix("Virtual COM"): return [POSCommand.usbMode(virtualCOM: true)]
        case let l where l.hasPrefix("Fix USB"): return [POSCommand.usbSerialNumber(fixed: true)]
        case let l where l.hasPrefix("Random USB"): return [POSCommand.usbSerialNumber(fixed: false)]
        // The combo has two items (ON, OFF); selection 2 does not exist in the UI.
        case let l where l.hasPrefix("CutWithBeep"): return i > 1 ? nil : [POSCommand.cutWithBeep(on: i == 0)]
        case let l where l.hasPrefix("Width"): return [try POSCommand.paperWidth(index: i)]
        case let l where l.hasPrefix("CloseLid"): return [try POSCommand.closeLid(index: i)]
        case let l where l.hasPrefix("Density"): return [try POSCommand.density(level: i + 1)]
        case let l where l.hasPrefix("Alarm 1048 take=0x1234"):
            return [try POSCommand.alarm(mode: i, takeTimeout: 0x1234, alarmTimeout: 0x5678)]
        case let l where l.hasPrefix("Alarm"): return [try POSCommand.alarm(mode: i, takeTimeout: 10, alarmTimeout: 300)]
        case let l where l.hasPrefix("PrintCodePage"): return POSCommand.printCodePageTable
        case let l where l.hasPrefix("SelfTest"): return [POSCommand.selfTest]
        case let l where l.hasPrefix("Factory"): return [POSCommand.restoreFactory]
        case let l where l.hasPrefix("DHCPopen"): return [POSCommand.dhcp(enabled: true)]
        case let l where l.hasPrefix("DHCPclose"): return [POSCommand.dhcp(enabled: false)]
        default:
            XCTFail("Unmapped capture \(c.label)")
            return nil
        }
    }

    func testEveryAdvancedCaptureMatches() throws {
        let all = try captures()
        XCTAssertEqual(all.count, 67)
        var compared = 0
        for capture in all {
            guard let built = try build(capture) else { continue }
            XCTAssertEqual(built.map(\.hexString), capture.sends, "\(capture.label) sel \(capture.selection)")
            compared += 1
        }
        XCTAssertEqual(compared, 63)
    }

    func testSensitivityHighSendMatchesCapture() throws {
        for capture in try captures() where capture.label.hasPrefix("Sensitivity 1027 SensH=1") {
            let sends = try POSCommand.sensitivity(level: 5, high: capture.selection + 1)
            XCTAssertEqual(sends[1].hexString, capture.sends[1])
            XCTAssertEqual(sends[0].hexString, "1F 1B 1F 83 04 05 06 30 05")
        }
    }

    // MARK: Black mark (emu_blackmark.txt), checklist rows 87–95

    func blackmarkLines() throws -> [String] {
        try String(contentsOf: try fixture("emu_blackmark", "txt"), encoding: .utf8).components(separatedBy: "\n")
    }

    /// The hex dump lines following a header line.
    func dumps(after header: String, in lines: [String]) -> [String] {
        guard let start = lines.firstIndex(where: { $0.hasPrefix(header) }) else { return [] }
        var out: [String] = []
        for line in lines[(start + 1)...] {
            guard line.hasPrefix("   ") else { break }
            let body = line.trimmingCharacters(in: .whitespaces)
            guard !body.hasPrefix("!!") else { continue }
            out.append(body.components(separatedBy: "   |")[0].trimmingCharacters(in: .whitespaces))
        }
        return out
    }

    func testBlackMarkStandardCaptures() throws {
        let lines = try blackmarkLines()
        for ptype in [0, 2] {
            for dir in [0, 1] {
                var bm = BlackMark()
                bm.direction = dir == 0 ? .feed : .back
                XCTAssertEqual([try bm.cutOffsetCommand().hexString],
                               dumps(after: "BM cut offset 1015 ptype=\(ptype) dir=\(dir) BLMLCUT=20:", in: lines))
                XCTAssertEqual([try bm.printStartCommand().hexString],
                               dumps(after: "BM print-to-cut 1018 ptype=\(ptype) dir=\(dir) BLMPRTCUT=20:", in: lines))
            }
        }
        let bm = BlackMark()
        XCTAssertEqual([BlackMark.off.hexString], dumps(after: "BM close 1014:", in: lines))
        XCTAssertEqual([BlackMark.on.hexString], dumps(after: "BM open 1023:", in: lines))
        XCTAssertEqual([try bm.maxLengthCommand().hexString], dumps(after: "BM max len 1067 BLMMAX=300:", in: lines))
        XCTAssertEqual([try bm.maxWidthCommand().hexString], dumps(after: "BM max width 1025 BLMWITCH=10:", in: lines))
    }

    /// The `76BM flag=1` lines: P76 units (divisor 0.176) for every printer type.
    /// Asserted: every cut-offset capture, and the print-start captures with PRTCUT 20, whose
    /// preceding cut-offset value has high byte 00. Not asserted: the print-start captures after
    /// LCUT 60 (`1C 07`), whose high byte carries the cut offset's 06 (the original's bug).
    /// `ptype 0 LCUT 20` captured no cut-offset send (emulation artifact) and is skipped.
    func testBlackMark76Captures() throws {
        let pattern = try NSRegularExpression(pattern: #"^76BM flag=1 ptype (\d) LCUT (\d+) MAX (\d+) PRTCUT (\d+) -> \[(.*)\] \[(.*)\]$"#)
        var cutChecked = 0, printChecked = 0
        for line in try blackmarkLines() {
            guard let m = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            func g(_ i: Int) -> String { String(line[Range(m.range(at: i), in: line)!]) }
            func sends(_ i: Int) -> [String] {
                g(i).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            }
            var bm = BlackMark()
            bm.units = .p76
            bm.cutOffset = Int(g(2))!
            bm.maxLength = Int(g(3))!
            bm.printStart = Int(g(4))!
            if let cut = sends(5).first {
                XCTAssertEqual(try bm.cutOffsetCommand().hexString, cut, line)
                cutChecked += 1
            }
            if bm.printStart == 20, let print = sends(6).first {
                XCTAssertEqual(try bm.printStartCommand().hexString, print, line)
                printChecked += 1
            }
        }
        XCTAssertEqual(cutChecked, 5)
        XCTAssertEqual(printChecked, 3)
    }

    func testBlackMarkTestTicketsMatchCaptures() throws {
        let lines = try blackmarkLines()
        var bm = BlackMark()
        XCTAssertEqual(bm.feedToNextPrintTest().map(\.hexString), dumps(after: "BM feed next print 1017", in: lines))
        XCTAssertEqual(bm.feedToNextCutTest().map(\.hexString), dumps(after: "BM feed next cut 1016 dir=0", in: lines))
        XCTAssertEqual(bm.printTicketTest().map(\.hexString), dumps(after: "BM print ticket 1083 dir=0", in: lines))
        bm.direction = .back
        XCTAssertEqual(bm.feedToNextCutTest().map(\.hexString), dumps(after: "BM feed next cut 1016 dir=1", in: lines))
        XCTAssertEqual(bm.printTicketTest().map(\.hexString), dumps(after: "BM print ticket 1083 dir=1", in: lines))
    }

    func testLanguageAndReplayCaptures() throws {
        let lines = try blackmarkLines()
        XCTAssertEqual([try POSCommand.fontLanguage(index: 2).hexString], dumps(after: "Language 1054 idx2:", in: lines))
        XCTAssertEqual([POSCommand.replay(on: true).hexString], dumps(after: "Replay ON:", in: lines))
        XCTAssertEqual([POSCommand.replay(on: false).hexString], dumps(after: "Replay OFF:", in: lines))
    }
}
