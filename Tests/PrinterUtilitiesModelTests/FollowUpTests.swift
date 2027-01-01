import XCTest
import G80Core
import POSTestCore
import PrinterKit
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// Decision review, non-blocking items 1, 2, 7, 8, 9 and 10.
@MainActor
final class FollowUpTests: XCTestCase {
    private let echo = Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F])

    private func g80(_ wire: Wire) -> AppModel {
        let app = makeApp(wire, tool: .g80)
        let echo = self.echo
        wire.respond = { $0 == G80.live ? echo : nil }
        app.detect.apply([printerA])
        app.selectUSB(printerA.id)
        return app
    }

    // MARK: 1. A timed send joined to the monitor

    /// Stop the timed send while its first open waits: nothing is written after Stop, and the
    /// monitor goes on.
    func testAStoppedTimedSendWritesNothingAfterStop() async throws {
        let wire = Wire(), barrier = Barrier()
        let app = g80(wire)
        wire.openHook = { _ in await barrier.wait() }
        app.g80.toggleTimer(send: false)
        XCTAssertTrue(app.g80.monitoring)
        app.g80.editor = "Q"
        app.g80.interval = "10"
        app.g80.toggleTimer(send: true)
        XCTAssertTrue(app.g80.repeating)
        let opening = await eventually { barrier.entered }
        XCTAssertTrue(opening, "the timed send's open waits")
        app.g80.toggleTimer(send: true)
        XCTAssertFalse(app.g80.repeating)
        XCTAssertTrue(app.g80.monitoring)
        barrier.release()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix(" 51") }, "\(wire.writes)")
        XCTAssertTrue(app.g80.monitoring, "the monitor goes on")
        await app.g80.stopAll()
    }

    // MARK: 8. Stop says how many timed sends completed

    func testStoppingATimedSendSaysHowManyCompleted() async throws {
        let wire = Wire()
        let app = g80(wire)
        app.g80.editor = "Q"
        app.g80.interval = "10"
        app.g80.toggleTimer(send: true)
        let sent = await eventually { wire.writes.filter { $0.hasSuffix(" 51") }.count >= 2 }
        XCTAssertTrue(sent)
        app.g80.toggleTimer(send: true)
        let stopped = await eventually { !app.g80.timing }
        XCTAssertTrue(stopped)
        let count = wire.writes.filter { $0.hasSuffix(" 51") }.count
        XCTAssertEqual(app.g80.notice, "Timed send stopped. Sends completed: \(count).")
    }

    // MARK: 7. A partial send keeps its count when the window closes

    func testClosingDuringAPOSSendReportsWhatWasSent() async throws {
        let wire = Wire(), barrier = Barrier()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.status = "Earlier status"
        let opens = OpenCount()
        wire.openHook = { _ in
            if opens.next() == 2 { await barrier.wait() }
        }
        let operation = try XCTUnwrap(app.pos.prepare([Data([0x31]), Data([0x32]), Data([0x33])]))
        let run = Task { await app.pos.run(operation) }
        let waiting = await eventually { barrier.entered }
        XCTAssertTrue(waiting, "the second open waits")
        app.windowClosed()
        barrier.release()
        let sent = await run.value
        XCTAssertFalse(sent)
        XCTAssertEqual(app.pos.status,
                       "1 of 3 steps sent, then it stopped. The printer selection changed or the window closed.")
        await app.windowLifecycleSettled()
    }

    // MARK: 2. Free-form Wi-Fi commands

    func testAnUnknownWiFiCommandShowsOnlyItsName() throws {
        let wire = Wire()
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.settings.net.command = "AT+PASS secret123"
        let operation = try XCTUnwrap(app.pos.prepareWiFiCommand())
        XCTAssertEqual(operation.confirmationDetail, "AT+PASS " + G80Command.redacted)
        XCTAssertTrue(operation.sensitive, "kept out of the traffic log")
        for command in ["AT+PASS=secret123", "at+pass secret123", "ATPASS secret123", "secret123", "AT+SIP=secret123",
                        "AT+SIP=1,secret123", "AT+LAP=a,b", "AT+LAP=ssid,secret123,not-an-ip", "AT+LAP=\"ssid,secret123,1.2.3.4"] {
            let detail = POSAppModel.redacted(wifiCommand: command)
            XCTAssertFalse(detail.contains("secret123"), "\(command) → \(detail)")
        }
    }

    func testAQuotedSSIDWithACommaStillHidesTheKey() throws {
        let command = "AT+LAP=\"Cafe, upstairs\",secret123,192.168.2.1"
        XCTAssertEqual(POSAppModel.redacted(wifiCommand: command),
                       "AT+LAP=\"Cafe, upstairs\"," + G80Command.redacted + ",192.168.2.1")
        XCTAssertEqual(POSAppModel.redacted(wifiCommand: "AT+SIP=1,192.168.2.106"), "AT+SIP=1,192.168.2.106")
        XCTAssertEqual(POSAppModel.redacted(wifiCommand: "AT+SIP=0"), "AT+SIP=0")
        XCTAssertEqual(POSAppModel.redacted(wifiCommand: "AT+LAP=OCPP-C581,123456789,192.168.2.1"),
                       "AT+LAP=OCPP-C581," + G80Command.redacted + ",192.168.2.1")
    }

    // MARK: 9. Two interfaces with one address

    func testTheLocalInterfaceIsChosenByIdentityNotAddress() throws {
        let en0 = IPv4Interface(name: "en0", address: "192.0.2.10", mask: "255.255.255.0", broadcast: "192.0.2.255")
        let en7 = IPv4Interface(name: "en7", address: "192.0.2.10", mask: "255.255.255.0", broadcast: "192.0.2.255")
        let app = makeApp(Wire(), interfaces: Interfaces([en0, en7]))
        app.pos.refreshLocalIP()
        app.pos.localInterfaceID = en7.id
        XCTAssertEqual(try app.pos.chosenInterface(), en7)
        app.pos.refreshLocalIP()
        XCTAssertEqual(app.pos.localInterfaceID, en7.id, "a refresh keeps the choice")
    }

    // MARK: 10. Ping uses the canonical address

    func testPingSendsTheCanonicalAddress() async {
        let pinged = Wire()
        let ping = PingModel { host in
            pinged.record(host)
            return .milliseconds(1)
        }
        ping.start(host: " 127.000.0.010 ")
        let done = await eventually { !pinged.events.isEmpty }
        XCTAssertTrue(done)
        ping.stop()
        XCTAssertEqual(pinged.events.first, "127.0.0.10")
        XCTAssertTrue(ping.lines.allSatisfy { !$0.contains("000") }, "\(ping.lines)")
    }
}

/// A thread-safe count.
private final class OpenCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    /// Count one more and return the new total.
    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

// MARK: - Review of 4d31e6e

extension FollowUpTests {
    /// N4: closing the window during a timed send writes the count to the log and keeps it
    /// as the notice.
    func testClosingTheWindowKeepsTheTimedSendCount() async throws {
        let w = Wire(), a = g80(w)
        a.g80.editor = "Q"
        a.g80.interval = "20"
        a.g80.toggleTimer(send: true)
        guard await eventually(.seconds(3), { w.writes.count >= 2 }) else { return XCTFail() }
        a.windowClosed()
        await a.windowLifecycleSettled()
        let count = w.writes.filter { $0.hasSuffix(" 51") }.count
        let text = "Timed send stopped. Sends completed: \(count)."
        XCTAssertEqual(a.g80.notice, text)
        XCTAssertTrue(a.log.entries.contains { $0.note == text }, "\(a.log.entries.compactMap(\.note))")
    }

    /// N4: Stop writes the count to the log too.
    func testStoppingATimedSendLogsTheCount() async throws {
        let w = Wire(), a = g80(w)
        a.g80.editor = "Q"
        a.g80.interval = "10"
        a.g80.toggleTimer(send: true)
        guard await eventually(.seconds(3), { w.writes.filter { $0.hasSuffix(" 51") }.count >= 2 }) else { return XCTFail() }
        a.g80.toggleTimer(send: true)
        let stopped = await eventually { !a.g80.timing }
        XCTAssertTrue(stopped)
        let count = w.writes.filter { $0.hasSuffix(" 51") }.count
        let text = "Timed send stopped. Sends completed: \(count)."
        let logged = await eventually { a.log.entries.last { $0.note?.hasPrefix("Timed send stopped") == true }?.note == text }
        XCTAssertTrue(logged, "\(a.log.entries.compactMap(\.note))")
    }
}
