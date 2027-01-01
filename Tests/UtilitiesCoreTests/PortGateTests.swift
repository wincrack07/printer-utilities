import XCTest
@testable import UtilitiesCore

@MainActor
final class PortGateTests: XCTestCase {
    func testLongOperationRefusesOtherOwnersButNotItsOwn() async throws {
        let gate = PortGate()
        let lease = try await gate.begin(GateActivity(.pos, "AutoSend"))
        var ran = false
        do {
            try await gate.run(.g80) { ran = true }
            XCTFail("G80 ran during AutoSend")
        } catch let error as GateBusyError {
            XCTAssertEqual(error.holder, GateActivity(.pos, "AutoSend"))
        }
        XCTAssertFalse(ran)
        do {
            _ = try await gate.begin(GateActivity(.console, "Hex console"))
            XCTFail("Console opened during AutoSend")
        } catch is GateBusyError {}
        try await gate.run(.pos) { ran = true }
        XCTAssertTrue(ran)
        XCTAssertEqual(gate.refusal(for: .g80)?.name, "AutoSend")
        gate.end(lease)
        gate.end(lease)
        XCTAssertNil(gate.refusal(for: .g80))
        try await gate.run(.g80) {}
        XCTAssertFalse(gate.isBusy)
    }

    func testShortOperationsOfAnotherOwnerQueueInOrder() async throws {
        let gate = PortGate()
        var order: [String] = []
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let pos = Task { @MainActor in
            try await gate.run(.pos) {
                order.append("pos start")
                for await _ in stream { break }
                order.append("pos end")
            }
        }
        while gate.running[.pos] == nil { await Task.yield() }
        let g80 = Task { @MainActor in try await gate.run(.g80) { order.append("g80") } }
        while gate.waiting == 0 { await Task.yield() }
        // A later POS request waits behind the G80 one instead of starving it.
        let pos2 = Task { @MainActor in try await gate.run(.pos) { order.append("pos 2") } }
        while gate.waiting < 2 { await Task.yield() }
        XCTAssertEqual(order, ["pos start"])
        continuation.yield()
        try await pos.value
        try await g80.value
        try await pos2.value
        XCTAssertEqual(order, ["pos start", "pos end", "g80", "pos 2"])
        XCTAssertFalse(gate.isBusy)
    }

    func testLeaseWaitsBehindAnEarlierRequestOfAnotherOwner() async throws {
        let gate = PortGate()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let pos = Task { @MainActor in try await gate.run(.pos) { for await _ in stream { break } } }
        while gate.running[.pos] == nil { await Task.yield() }
        let g80 = Task { @MainActor in try await gate.run(.g80) {} }
        while gate.waiting == 0 { await Task.yield() }
        let lease = Task { @MainActor in try await gate.begin(GateActivity(.pos, "AutoSend")) }
        while gate.waiting < 2 { await Task.yield() }
        continuation.yield()
        try await pos.value
        // G80 was first in line, so it runs before the lease is granted.
        try await g80.value
        let granted = try await lease.value
        XCTAssertEqual(gate.longActivity?.name, "AutoSend")
        gate.end(granted)
    }

    func testReleaseHandlerRunsOnlyWhenTheOwnerChanges() async throws {
        let gate = PortGate()
        var released: [GateOwner] = []
        gate.setReleaser(.pos) { released.append(.pos) }
        gate.setReleaser(.g80) { released.append(.g80) }
        try await gate.run(.pos) {}
        try await gate.run(.pos) {}
        XCTAssertEqual(released, [])
        try await gate.run(.g80) {}
        XCTAssertEqual(released, [.pos])
        try await gate.run(.g80) {}
        let lease = try await gate.begin(GateActivity(.g80, "Status monitor"))
        gate.end(lease)
        XCTAssertEqual(released, [.pos])
        try await gate.run(.pos) {}
        XCTAssertEqual(released, [.pos, .g80])
    }

    func testFailingOperationReleasesTheGate() async {
        struct Failure: Error {}
        let gate = PortGate()
        do {
            try await gate.run(.g80) { throw Failure() }
            XCTFail()
        } catch {}
        XCTAssertFalse(gate.isBusy)
    }
    /// A cancelled waiter leaves the queue at once, throws CancellationError, never runs its
    /// body and never acquires a lease later; the request behind it is admitted instead.
    func testCancelledWaitersLeaveTheQueueAndNeverRun() async throws {
        let gate = PortGate()
        var ran: [String] = []
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let g80 = Task { @MainActor in try await gate.run(.g80) { for await _ in stream { break } } }
        while gate.running[.g80] == nil { await Task.yield() }
        let send = Task { @MainActor in try await gate.run(.pos) { ran.append("pos send") } }
        let autoSend = Task { @MainActor in try await gate.begin(GateActivity(.pos, "AutoSend")) }
        while gate.waiting < 2 { await Task.yield() }
        let console = Task { @MainActor in try await gate.run(.console) { ran.append("console") } }
        while gate.waiting < 3 { await Task.yield() }

        send.cancel()
        autoSend.cancel()
        do {
            try await send.value
            XCTFail("a cancelled send ran")
        } catch is CancellationError {}
        do {
            _ = try await autoSend.value
            XCTFail("a cancelled AutoSend got a lease")
        } catch is CancellationError {}
        XCTAssertEqual(gate.waiting, 1, "cancelled waiters are removed by ID")

        continuation.yield()
        try await g80.value
        try await console.value
        XCTAssertEqual(ran, ["console"])
        XCTAssertTrue(gate.leases.isEmpty)
        XCTAssertFalse(gate.isBusy)
    }

    /// A task cancelled while its release handler runs does no work and publishes no lease.
    func testCancellationDuringReleaseHandlerPublishesNothing() async throws {
        let gate = PortGate()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        gate.setReleaser(.pos) { for await _ in stream { break } }
        try await gate.run(.pos) {}
        var ran = false
        let lease = Task { @MainActor in try await gate.begin(GateActivity(.g80, "Status monitor")) }
        let run = Task { @MainActor in try await gate.run(.g80) { ran = true } }
        while gate.running[.g80] == nil { await Task.yield() }
        lease.cancel()
        run.cancel()
        continuation.yield()
        continuation.finish()
        do {
            _ = try await lease.value
            XCTFail("lease published after cancellation")
        } catch is CancellationError {}
        do {
            try await run.value
            XCTFail("body ran after cancellation")
        } catch is CancellationError {}
        XCTAssertFalse(ran)
        XCTAssertTrue(gate.leases.isEmpty)
        XCTAssertFalse(gate.isBusy)
    }
}
