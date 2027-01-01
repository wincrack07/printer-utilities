import Foundation
import PrinterKit
import XCTest

@testable import G80Core

struct Examples: Decodable {
  struct Read: Decodable {
    let request: String
    let expectBytes: Int
  }
  struct Page: Decodable {
    let id: UInt8
    let write, printSHA256: String?
    let printSize: Int?
  }
  struct Pair: Decodable { let request, reply: String }
  let parameterReads: [Read]
  let codePages: [Page]
  let syntheticResponses: [Pair]
  let dynamicWrites: [String: String]
}

func fixture<T: Decodable>(_ name: String) throws -> T {
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
  return try JSONDecoder().decode(
    T.self,
    from: Data(contentsOf: root.appendingPathComponent("docs/specs/g80/resources/\(name).json")))
}

func commands() throws -> [String: Data] {
  let source: [String: String] = try fixture("commands")
  return try source.mapValues { try HexCodec.parse($0) }
}
