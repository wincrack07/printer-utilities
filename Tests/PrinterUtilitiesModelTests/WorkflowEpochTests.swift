import XCTest
import G80Core
import POSTestCore
@testable import PrinterKit
@testable import PrinterUtilitiesModel

/// A workflow captures the interruption count when the user accepts it, and every later stage is
/// refused for good once a frame to any of its destinations was interrupted since (review of
/// 4070810..93fa277, finding 7).
@MainActor
final class WorkflowEpochTests: XCTestCase {
    /// Driver Print's default-queue lookup awaits before the operation exists: an interruption
    /// and its acknowledgement during that wait still refuse the old click.
    func testADriverPrintClickedBeforeAnInterruptionIsNeverSubmitted() async throws {
        let spooler = FakeSpooler(queues: ["Q"], defaultQueue: "Q"), barrier = Barrier()
        let a = makeApp(Wire(), spooler: spooler)
        spooler.defaultHook = { await barrier.wait() }
        let print = Task { await a.pos.driverPrint() }
        guard await eventually(.seconds(3), { barrier.entered }) else { barrier.release(); return XCTFail() }
        a.dispatch.frameInterrupted(.usb(printerA))
        a.acknowledgeRestart("01100000")
        barrier.release()
        await print.value
        XCTAssertTrue(spooler.jobs.isEmpty)
        XCTAssertEqual(a.pos.status, "The printer was restarted after this was started. Start it again.")
        await a.pos.driverPrint()
        XCTAssertEqual(spooler.jobs.count, 1, "a new click prints")
        await a.shutdown()
    }

    /// Home's new address: the verification at the new address is accepted later, but under the
    /// count captured with the confirmation, so an interruption there since refuses it.
    func testHomeDoesNotVerifyANewAddressInterruptedAfterTheConfirmation() async throws {
        let wire = Wire(), printer = ScriptedG80(), a = makeApp(wire, tool: nil)
        wire.respond = { printer.respond($0) }
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        a.home.setFamily(.g80)
        let operation = try XCTUnwrap(a.home.prepare(.address(ip: "127.0.0.3", mask: "", gateway: "127.0.0.1")))
        a.dispatch.frameInterrupted(.tcp(host: "127.0.0.3", port: 9100, connectTimeout: nil))
        a.acknowledgeRestart("127.0.0.3:9100")
        await a.home.run(operation)
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("net 127.0.0.3") }, "\(wire.writes)")
        await a.shutdown()
    }

    /// AutoSend stopped while its frame is being written: the frame's failure is still reported
    /// and logged (finding 8).
    func testAutoSendReportsAFrameThatFailedAfterStop() async throws {
        let port = LostCompletionPort()
        var e = AppEnvironment()
        e.posTransports = { _ in port }
        e.defaults = temporaryDefaults()
        e.usbSnapshots = { AsyncStream { $0.finish() } }
        e.usbDiscover = { [] }
        let a = AppModel(settingsURL: temporarySettingsURL(), environment: e)
        a.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        a.pos.currentTab = ContentBuffer(text: POSHex.format(G80.clearLogo), hexMode: true)
        a.pos.setAutoSend(true)
        guard await eventually(.seconds(3), { port.pipe.barrier.entered }) else { port.pipe.barrier.release(); return XCTFail() }
        a.pos.setAutoSend(false)
        port.pipe.barrier.release()
        await a.pos.stopAutoSend()
        _ = await drain(a.log)
        let message = "The transfer of 15 bytes stopped before the printer confirmed it."
        XCTAssertTrue(a.pos.status.hasPrefix(message), a.pos.status)
        XCTAssertTrue(a.log.entries.contains { $0.note?.hasPrefix(message) == true }, a.log.exportText())
        XCTAssertEqual(a.restartNeeded, ["127.0.0.1:9100"])
        await a.shutdown()
    }

    /// Driver Print's “Printer…” is admitted right before the dialog opens: refused under a
    /// quarantine and once the app quits (finding 4). No dialog is shown in tests.
    func testThePrintDialogIsAdmittedLikeEveryOtherWrite() async throws {
        let spooler = FakeSpooler(queues: ["Office"]), a = makeApp(Wire(), spooler: spooler)
        a.updateSettings { $0.driverQueue = "Office" }
        a.dispatch.frameInterrupted(.usb(printerA))
        await a.pos.printWithDialog()
        XCTAssertTrue(spooler.dialogs.isEmpty, "quarantined")
        XCTAssertEqual(a.pos.status, "The last transfer to this printer stopped partway. Switch it off and on first.")
        a.acknowledgeRestart("01100000")
        await a.pos.printWithDialog()
        XCTAssertEqual(spooler.dialogs.map(\.queue), ["Office"])
        XCTAssertEqual(spooler.dialogs.map(\.title), [DriverTest.dialogTitle])
        await a.prepareToQuit()
        await a.pos.printWithDialog()
        XCTAssertEqual(spooler.dialogs.count, 1, "after the quit")
        XCTAssertTrue(spooler.jobs.isEmpty)
    }
}
