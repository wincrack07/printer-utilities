import Foundation
import PrinterKit

/// Single owner for a printer. A reentrant actor call cannot split a batch.
/// Timers can keep the link between ticks. Call stop after cancelling the last timer.
public actor Session {
  private let link: any PrinterTransport
  private let kind: Interface
  private let timeout: Duration
  /// The link's speed used for deadlines and the size cap, in bytes a second.
  private let rate: Int
  private var running = false
  private var stopping = false
  /// G014 Set when an Ethernet probe timed out or lacked the echo and the action
  /// ran anyway. The vendor did not gate TCP on the probe.
  public private(set) var unconfirmed = false

  /// Inject a real or scripted transport and its protocol-specific routing. `bytesPerSecond`
  /// is the link's speed (a serial port's, ``bytesPerSecond(serial:)``); writes never assume
  /// more than ``slowestRate``.
  package init(_ link: any PrinterTransport, kind: Interface, timeout: Duration = .seconds(2),
               bytesPerSecond: Int = Session.slowestRate) {
    self.link = link
    self.kind = kind
    self.timeout = timeout
    rate = max(1, min(bytesPerSecond, Self.slowestRate))
  }

  /// G034, G166 Finish pending I/O and release the handle.
  public func stop() async {
    stopping = true
    if !running { await link.close() }
  }

  private func transaction<T>(
    probe: Bool = true, keep: Bool = false,
    _ body: () async throws -> T
  ) async throws -> T {
    guard !running else { throw G80Error.busy }
    running = true
    stopping = false
    defer { running = false }
    do {
      try Task.checkCancellation()
      try await link.open()
      if probe {
        do {
          // The vendor matched the echo anywhere in the nine bytes.
          guard try await exchange(G80.live, 9).range(of: G80.echo) != nil else {
            throw G80Error.reply
          }
        } catch {
          guard kind == .ethernet, Self.unanswered(error) else { throw error }
          unconfirmed = true
        }
      }
      let result = try await body()
      if !keep || stopping { await link.close() }
      return result
    } catch {
      await link.close()
      throw error
    }
  }

  private static func unanswered(_ error: Error) -> Bool {
    if case TransportError.timeout = error { return true }
    return error as? G80Error == .reply
  }

  private func exchange(_ bytes: Data, _ count: Int) async throws -> Data {
    try await link.exchange(bytes, responseLength: count, timeout: timeout)
  }

  /// The speed every write assumes at most, in bytes a second: serial at 9600 baud. USB and
  /// the network are assumed no faster, so their deadlines stay generous; a slower serial
  /// port uses its own rate.
  public static let slowestRate = 900

  /// A serial port's speed in bytes a second: its baud over the bits of one character
  /// (start, data, parity, stop).
  public static func bytesPerSecond(serial configuration: SerialConfiguration) -> Int {
    let bits = 1 + configuration.dataBits + (configuration.parity == .none ? 0 : 1) + configuration.stopBits
    return max(1, configuration.baud / bits)
  }

  /// The largest write at `bytesPerSecond`: its deadline is 30 minutes. A larger write is
  /// refused before the port is opened, so a frame never runs, and quitting never waits,
  /// longer than that.
  public static func largestWrite(bytesPerSecond: Int) -> Int { (1_800 - 10) * max(1, bytesPerSecond) }

  /// The largest write at ``slowestRate`` (9600 baud and every faster link).
  public static let largestWrite = largestWrite(bytesPerSecond: slowestRate)

  /// A write's deadline: 10 s, plus its bytes at `bytesPerSecond`.
  public static func writeDeadline(bytes: Int, bytesPerSecond: Int = slowestRate) -> Duration {
    .seconds(bytes / max(1, bytesPerSecond) + 10)
  }

  /// Refuse, before anything is opened, bytes that could not be written within 30 minutes.
  private func fits(_ packets: [Data]) throws {
    let largest = Self.largestWrite(bytesPerSecond: rate)
    guard packets.allSatisfy({ $0.count <= largest }) else { throw G80Error.tooLarge }
  }

  private func write(_ bytes: Data, frame: Bool = false) async throws {
    try fits([bytes])
    try await link.write(bytes, options: .init(timeout: Self.writeDeadline(bytes: bytes.count, bytesPerSecond: rate),
                                               frame: frame))
  }

  /// G010–G012 Probe one independently selected interface.
  public func test() async throws {
    try await transaction(probe: false) {
      guard try await exchange(kind.probe, 8) == kind.echo else { throw G80Error.reply }
    }
  }

  /// G013 Reopen for the separately confirmed feed and cut.
  public func feedAndCut() async throws {
    try await transaction(probe: false) {
      try await write(G80.feed)
      try await write(G80.cut)
    }
    if kind == .serial { try await Task.sleep(for: .seconds(1)) }
  }

  /// G014, G038 Gated single or multi-packet action. `frame` marks each packet as one
  /// protocol frame (an NV logo definition): the probe and the check before the write stay
  /// cancellable, and once its first byte is written the packet is sent to the end.
  public func send(_ packets: [Data], skipUSBProbe: Bool = false, frame: Bool = false) async throws {
    guard !packets.isEmpty, packets.allSatisfy({ !$0.isEmpty }) else { throw G80Error.invalid }
    try fits(packets)
    try await transaction(probe: !(kind == .usb && skipUSBProbe)) {
      for data in packets {
        try Task.checkCancellation()
        try await write(data, frame: frame)
      }
    }
  }

  /// G015, G119, G140–G144, G167 Exact-length query, optionally routed directly.
  public func query(_ command: Data, length: Int, probe: Bool = true) async throws -> Data {
    try await transaction(probe: probe) { try await exchange(command, length) }
  }

  /// G033 Send one timer tick. Print data has no reply, so Ethernet drops stale
  /// input instead of waiting for the nine bytes the vendor reader requested. `check` runs
  /// immediately before the write, after the port is open; throwing stops the tick unsent.
  public func timedSend(_ bytes: Data, check: @Sendable () async throws -> Void = {}) async throws {
    guard !bytes.isEmpty else { throw G80Error.invalid }
    try fits([bytes])
    try await transaction(probe: false, keep: true) {
      if kind == .ethernet { try await link.discardInput() }
      try await check()
      try await write(bytes)
    }
  }

  /// G165 A direct live read, without an additional probe.
  public func tick() async throws -> Status {
    try await transaction(probe: false, keep: true) { try await Status(exchange(G80.live, 9)) }
  }

  /// G128 The live read immediately precedes the sensor query.
  public func status() async throws -> Status {
    try await transaction(probe: false) {
      _ = try await Status(exchange(G80.live, 9))
      return try await Status(exchange(G80.detail, 13), detailed: true)
    }
  }

  /// G037 Read in table order, retaining good values if a device returns an
  /// unknown option. Transport failures still abort the operation immediately.
  public func readSelected(_ form: Parameters) async throws -> (
    form: Parameters, rejected: [Parameter]
  ) {
    try await transaction {
      var result = form
      var rejected = [Parameter]()
      for field in Parameter.allCases where result.includes(field) {
        let bytes = try await exchange(field.read, field.length)
        do { try result.apply(bytes, to: field) } catch { rejected.append(field) }
      }
      return (result, rejected)
    }
  }

  /// Require every selected reply to be valid.
  public func readAll(_ form: Parameters) async throws -> Parameters {
    let result = try await readSelected(form)
    guard result.rejected.isEmpty else { throw G80Error.reply }
    return result.form
  }

  /// G121–G126 Clear in counter order and reload even for an empty selection.
  public func clear(_ fields: Set<Counter>) async throws -> [Counter: Int] {
    if !fields.isEmpty { try await send(Counter.allCases.filter(fields.contains).map(\.clear)) }
    return try await Counter.parse(query(G80.counters, length: 30))
  }

  /// G132, G148 One cut per write. Ethernet needs a delay even after the last.
  public func cuts(_ text: String) async throws {
    guard let count = Int32(text) else { throw G80Error.invalid }
    guard count > 0 else { return }
    try await transaction(probe: kind != .usb) {
      for _ in 0..<count {
        try Task.checkCancellation()
        try await write(G80.cut)
        if kind == .ethernet { try await Task.sleep(for: .milliseconds(100)) }
      }
    }
  }

  /// G156 This is a three-stage procedure using prevalidated *current* settings.
  public func factory(_ packets: [Data]) async throws {
    guard packets.allSatisfy({ !$0.isEmpty }) else { throw G80Error.invalid }
    try await send([G80.clearAll])
    if !packets.isEmpty { try await send(packets) }
    try await send([PrinterTest.long.packet])
  }
}
