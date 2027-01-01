import XCTest
@testable import PrinterKit

/// A serial channel's drain and close have one owner: a drain that timed out keeps its helper,
/// the close reuses it instead of starting a second `tcdrain` on the same descriptor, and the
/// descriptor is closed only once no helper is blocked on it. Fake system calls only: no device,
/// no pseudo-terminal.
final class SerialDrainTests: XCTestCase {
    func testADrainThatTimedOutAndTheCloseShareOneHelper() throws {
        let fake = FakeSerialSystem()
        let channel = SerialChannel(testing: fake.system, drainLimit: 0.2)
        XCTAssertThrowsError(try channel.drain(timeout: 0.05))
        XCTAssertFalse(channel.usable)
        channel.closeChannel()
        XCTAssertTrue(fake.waitUntilClosed(), "closed once the stalled output was discarded")
        XCTAssertEqual(fake.maxActive, 1, "never two tcdrain calls on one descriptor")
        XCTAssertEqual(fake.closes, 1)
        XCTAssertFalse(fake.closedWhileDraining)
        XCTAssertEqual(fake.drainsAfterClose, 0)
        XCTAssertEqual(fake.drained, [false], "restored at once: the output was discarded")
    }

    func testADrainThatFinishesLeavesTheChannelUsableAndTheCloseDrainsAgain() throws {
        let fake = FakeSerialSystem()
        fake.blocks = false
        let channel = SerialChannel(testing: fake.system, drainLimit: 0.2)
        XCTAssertNoThrow(try channel.drain(timeout: 1))
        XCTAssertTrue(channel.usable)
        channel.closeChannel()
        XCTAssertTrue(fake.waitUntilClosed())
        XCTAssertEqual(fake.closes, 1)
        XCTAssertEqual(fake.drained, [true])
        XCTAssertEqual(fake.maxActive, 1)
    }
}

/// `tcdrain` that blocks until the output is discarded (or returns at once), recording how many
/// run together and whether any runs after, or during, the close.
final class FakeSerialSystem: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var _maxActive = 0
    private var flushed = false
    private var closed = false
    private var _closes = 0
    private var _closedWhileDraining = false
    private var _drainsAfterClose = 0
    private var _drained: [Bool] = []
    private var _blocks = true
    var blocks: Bool {
        get { lock.withLock { _blocks } }
        set { lock.withLock { _blocks = newValue } }
    }
    var maxActive: Int { lock.withLock { _maxActive } }
    var closes: Int { lock.withLock { _closes } }
    var closedWhileDraining: Bool { lock.withLock { _closedWhileDraining } }
    var drainsAfterClose: Int { lock.withLock { _drainsAfterClose } }
    var drained: [Bool] { lock.withLock { _drained } }

    var system: SerialSystem {
        SerialSystem(drain: { [self] _ in
            let blocks = lock.withLock { () -> Bool in
                active += 1
                _maxActive = max(_maxActive, active)
                if closed { _drainsAfterClose += 1 }
                return _blocks
            }
            let end = Date().addingTimeInterval(5)
            while blocks, !lock.withLock({ flushed }), Date() < end { usleep(1000) }
            lock.withLock { active -= 1 }
            return 0
        }, discardOutput: { [self] _ in
            lock.withLock { flushed = true }
        }, restoreAndClose: { [self] _, _, drained in
            lock.withLock {
                if active > 0 { _closedWhileDraining = true }
                closed = true
                _closes += 1
                _drained.append(drained)
            }
        })
    }

    func waitUntilClosed() -> Bool {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            if lock.withLock({ closed && active == 0 }) { return true }
            usleep(1000)
        }
        return false
    }
}
