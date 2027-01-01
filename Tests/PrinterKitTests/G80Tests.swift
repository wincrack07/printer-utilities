import XCTest
import CryptoKit
import PrinterKit

final class G80Tests: XCTestCase {
    private struct Examples: Decodable {
        struct Parameter: Decodable {
            let request, contains: String
            let expectBytes: Int
        }
        struct Page: Decodable {
            let label: String
            let id: UInt8
            let write, printSHA256: String?
            let printSize: Int?
        }
        struct Response: Decodable { let request, reply: String }
        let parameterReads: [Parameter]
        let codePages: [Page]
        let syntheticResponses: [Response]
        let dynamicWrites: [String:String]
    }

    private func resource<T: Decodable>(_ name: String) throws -> T {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appendingPathComponent("docs/specs/g80/resources/\(name).json")))
    }

    private func commands() throws -> [String:Data] {
        let source: [String:String] = try resource("commands")
        return try source.mapValues { try HexCodec.parse($0) }
    }

    func testCodePageJobs() throws {
        let fixtures: Examples = try resource("examples")
        let c = try commands()
        var count = 0
        for page in fixtures.codePages {
            guard let write = page.write else { XCTAssertEqual(page.id, 33); continue }
            let label = try PrinterTextEncoding.windows1252.encode(page.label, unmappable: .fail)
            XCTAssertEqual((c["CODEPAGE_SETTING_HEADER"]! + Data([page.id])).hexString, write)
            var job = ESCPOS.initialize + Data([28,46,27,51,107]) + ESCPOS.codePage(page.id)
            job += try ESCPOS.size(width: 2, height: 2) + label
            job += c["CODEPAGE_PRINT_CHAR1"]! + label + c["CODEPAGE_PRINT_CHAR2"]!
            XCTAssertEqual(job.count, page.printSize)
            XCTAssertEqual(HexCodec.format(Data(SHA256.hash(data: job)), separator: "", uppercase: false), page.printSHA256)
            count += 1
        }
        XCTAssertEqual(count, 71)
    }

    func testReads() async throws {
        let fixtures: Examples = try resource("examples")
        let header = try XCTUnwrap(commands()["READ_ALL_HEADER"])
        XCTAssertEqual(fixtures.parameterReads.count, 28)
        for read in fixtures.parameterReads {
            let request = try header + HexCodec.parse(read.contains) + Data([1])
            XCTAssertEqual(request.hexString, read.request)
            XCTAssertGreaterThan(read.expectBytes, 8)
        }
        let replies = try fixtures.syntheticResponses.map { try HexCodec.parse($0.reply) }
        let t = MockTransport(replies: replies, maxRead: 2)
        try await t.open()
        var all: [Data] = []
        for (i, pair) in fixtures.syntheticResponses.enumerated() {
            let bytes = try await t.exchange(HexCodec.parse(pair.request), responseLength: [13,30,10,11][i], timeout: .seconds(1))
            all.append(bytes)
        }
        XCTAssertEqual(all[0].byte(at: 8), 0x3c)
        XCTAssertEqual(all[0].uint16BE(at: 9), 24000)
        XCTAssertEqual(all[0].uint16BE(at: 11), 42)
        XCTAssertEqual([8,12,16].compactMap(all[1].uint32BE), [1000,200,3])
        XCTAssertEqual([20,22].compactMap(all[1].uint16BE), [4,5])
        XCTAssertEqual(all[2].uint16BE(at: 8), 250)
        XCTAssertEqual(all[3].bytes(at: 8..<11), Data([1,3,7]))
    }

    func testDynamicPackets() throws {
        let fixtures: Examples = try resource("examples")
        let c = try commands()
        let abc = Data("ABC".utf8)
        let packets: [String: Data] = try [
            "SetIP 192.168.1.2": c["IP_SETTING_HEADER"]! + Data([192,168,1,2]),
            "SetGateway 192.168.1.1": c["GATEWAY_SETTING_HEADER"]! + Data([192,168,1,1]),
            "Serial number ABC": c["SN_SETTING_HEADER"]! + abc.fixedLength(32),
            "Wi-Fi name ABC": c["WIFI_NAME_SET"]! + abc.fixedLength(16),
            "Software DIP all unchecked, baud 115200": c["DIP_VALUE_SETTING_HEADER"]! + Data([0x7f]),
            "Cut beep on, duration 3, count 7": c["SET_CUT_BEEP"]! + Data([1,3,7]),
            "One logo, w=1, h=3, black white black": ESCPOS.defineNV([MonoBitmap(rows: ["#",".","#"])], alignment: .bottom)
        ]
        XCTAssertEqual(packets.mapValues { $0.hexString }, fixtures.dynamicWrites)
        var logo = MonoBitmap(width: 2, height: 9)
        logo[0,0] = true
        logo[0,8] = true
        logo[1,7] = true
        XCTAssertEqual(try ESCPOS.defineNV([logo], alignment: .bottom),
                       Data([28,113,1,1,0,2,0,128,1,1,0]) + Data(count: 12))
    }
}
