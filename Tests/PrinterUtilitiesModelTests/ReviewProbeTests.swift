import XCTest
import G80Core
import POSTestCore
import PrinterKit
import PrinterKitUI
import UtilitiesCore
@testable import PrinterUtilitiesModel

/// The third review's independent probes, adapted to operations: a confirmation now takes
/// a ``PrinterOperation`` when it opens instead of a pinned closure. What each probe
/// asserts is unchanged.
@MainActor
final class ReviewProbeTests: XCTestCase {
    private func net(_ wire: Wire) -> AppModel {
        let app = makeApp(wire)
        app.updateSettings { $0.port = .net; $0.printerIP = "127.0.0.1" }
        app.pos.newIP = "127.0.0.2"
        app.pos.newID = "127.0.0.3"
        app.pos.localAddresses = []
        return app
    }

    private func usb(_ wire: Wire) -> AppModel {
        let app = makeApp(wire, tool: .g80)
        wire.respond = { data in
            if data == G80.live { return Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F]) }
            if data == Parameter.ip.read { return Parameter.ip.key + Data(count: 6) + Data([127, 0, 0, 13]) }
            if data == Parameter.gateway.read { return Parameter.gateway.key + Data(count: 6) + Data([127, 0, 0, 4]) }
            return nil
        }
        app.detect.apply([printerA, printerB])
        app.selectUSB(printerA.id)
        return app
    }

    func testPartialAndTyped() async throws {
        let wire = Wire(), app = usb(wire)
        app.g80.form.selected = [.ip]
        app.g80.readSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertEqual(app.g80.form.ip, "127.0.0.13")
        app.selectUSB(printerB.id)
        app.g80.form.selected = [.gateway]
        app.g80.readSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertEqual(app.g80.form.gateway, "127.0.0.4")
        app.g80.form.selected.insert(.ip)
        app.g80.writeSelected()
        XCTAssertFalse(app.g80.canWriteSelected)
        XCTAssertEqual(app.g80.form.ip, "")
        app.g80.form.ip = "127.0.0.19"
        app.g80.write(.ip)
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(wire.writes.last?.hasSuffix("7F 00 00 13") == true, "\(wire.events)")
        var profile = Parameters()
        profile.ip = "127.0.0.9"
        profile.gateway = "127.0.0.1"
        profile.mac = "00:47:50:11:22:33"
        for field in Parameter.choices { profile.indices[field] = 0 }
        try app.g80.loadProfile(profile.profile())
        app.selectUSB(printerA.id)
        app.g80.form.selected = [.ip]
        app.g80.writeSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(wire.writes.last?.hasSuffix("7F 00 00 09") == true)
    }

    func testINI() async throws {
        let wire = Wire(), app = usb(wire)
        for i in 1...4 {
            let ip = "127.0.0.\(i)"
            app.importSettings(iniData(port: .com, ip: "127.0.0.19"))
            app.importSettings(iniData(port: .net, ip: ip, usbLocation: printerB.id))
            XCTAssertEqual(app.connection.host, ip)
            XCTAssertEqual(app.pos.settings.printerIP, ip)
            await app.connectConsole()
            await app.disconnectConsole()
            try await app.openG80()
            await app.pos.send(Data([0x33]))
            XCTAssertEqual(wire.deviceTargets.suffix(2).map(Wire.label), Array(repeating: "net \(ip):9100", count: 2))
            XCTAssertEqual(wire.writes.last, "net \(ip):9100 33")
            app.importSettings(iniData(port: .usb, usbLocation: printerA.id))
            XCTAssertEqual(app.resolveUSB(), printerA)
        }
    }

    func testAnyWait() async throws {
        for i in 1...3 {
            let wire = Wire(), app = usb(wire), signal = Signal()
            app.selectUSB(USBAutoDetect.anyPrinter)
            let hold = Task { try await app.gate.run(.pos) { await signal.wait() } }
            _ = await eventually { app.gate.isBusy }
            if i == 1 {
                app.g80.restart()
            } else if i == 2 {
                app.g80.toggleTimer(send: false)
            } else {
                app.g80.tests = []
                app.g80.testInterfaces()
            }
            let waiting = await eventually { app.gate.waiting == 1 }
            XCTAssertTrue(waiting, "request \(i) waits for the gate")
            app.detect.apply([printerB])
            await signal.fire()
            try await hold.value
            _ = await eventually { !app.g80.timing && !app.g80.busy }
            XCTAssertTrue(wire.deviceTargets.isEmpty)
            XCTAssertFalse(app.gate.isBusy)
        }
    }

    /// Finding 7: an identical snapshot after selecting A keeps a confirmed send valid.
    func testPOSSelectThenIdenticalSnapshot() async throws {
        let wire = Wire(), app = usb(wire)
        let operation = try XCTUnwrap(app.pos.prepare(Data([77])))
        app.detect.apply([printerA, printerB])
        let result = await app.pos.run(operation)
        XCTAssertTrue(result, app.pos.status)
    }

    func testRegistryOnly() async throws {
        let wire = Wire(), app = makeApp(wire)
        let p = USBPrinter(vendorID: 1, productID: 2, locationID: 3, registryEntryID: 11)
        let q = USBPrinter(vendorID: 1, productID: 2, locationID: 3, registryEntryID: 12)
        app.detect.apply([p])
        let operation = try XCTUnwrap(app.pos.prepare(Data([1])))
        app.detect.apply([p])
        _ = await app.pos.run(operation)
        await app.connectConsole()
        let write = try XCTUnwrap(app.prepareConsoleSend(Data([2])))
        await app.runConsole(write)
        app.detect.apply([q])
        _ = await eventually { app.consoleLease == nil }
        XCTAssertEqual(wire.writes.count, 2, "\(wire.events)")
        XCTAssertTrue(wire.writes.allSatisfy { $0.contains("r11") })
        XCTAssertFalse(USBPrinterTransport.Match(printer: p).accepts(q))
        XCTAssertFalse(app.gate.isBusy)
    }

    /// Finding 8: Send Anyway keeps the operation its alert presented, even when the prompt
    /// is dismissed before the send starts.
    func testSubnet() async throws {
        let wire = Wire(), app = net(wire)
        await app.pos.setNewIP()
        let first = try XCTUnwrap(app.pos.subnetPrompt)
        app.detect.apply([printerA])
        await app.pos.sendAnyway(first)
        XCTAssertTrue(wire.events.isEmpty)
        app.setKind(.tcp)
        await app.pos.setNewIP()
        let second = try XCTUnwrap(app.pos.subnetPrompt)
        let send = Task { await app.pos.sendAnyway(second) }
        app.pos.subnetPrompt = nil
        await send.value
        XCTAssertEqual(wire.writes.count, 1, "\(wire.events)")
    }

    func testLifecycle() async throws {
        let wire = Wire(), feeds = Feeds()
        var environment = AppEnvironment()
        environment.defaults = temporaryDefaults()
        environment.posTransports = wire.posFactory
        environment.deviceTransports = wire.deviceFactory
        environment.usbSnapshots = { feeds.stream() }
        environment.usbDiscover = { [] }
        let app = AppModel(settingsURL: temporarySettingsURL(), environment: environment)
        app.windowOpened()
        await app.windowLifecycleSettled()
        _ = await eventually { feeds.count > 0 }
        for _ in 0..<24 {
            app.windowClosed()
            app.windowOpened()
        }
        await app.windowLifecycleSettled()
        let count = feeds.count
        let ok = await eventually {
            feeds.yield([printerB])
            return app.detect.selectedID == printerB.id
        }
        XCTAssertTrue(ok, "\(count)")
        XCTAssertFalse(app.gate.closed)
        await app.pos.send(Data([12]))
        XCTAssertEqual(wire.writes, ["usb 01200000/0#12 0C"])
        app.windowClosed()
        await app.windowLifecycleSettled()
        XCTAssertFalse(app.gate.isBusy)
    }

    func testMonitor() async throws {
        let wire = Wire(), app = net(wire), signal = Signal(), first = OnceFlag()
        wire.openHook = { _ in if first.take() { await signal.wait() } }
        let monitor = app.pos.netMonitor
        monitor.start(host: "127.0.0.1", timeout: 1)
        let opening = await eventually { !wire.posTargets.isEmpty }
        XCTAssertTrue(opening)
        for i in 2...14 {
            monitor.stop()
            monitor.start(host: "127.0.0.\(i)", timeout: 1)
        }
        await signal.fire()
        _ = await eventually { wire.writes.count >= 2 }
        XCTAssertTrue(monitor.running)
        XCTAssertEqual(monitor.host, "127.0.0.14")
        XCTAssertEqual(monitor.leds, NetMonitor.allGreen)
        XCTAssertTrue(wire.writes.allSatisfy { $0.hasPrefix("net 127.0.0.14:4000") })
        await monitor.stopAndWait()
        XCTAssertFalse(monitor.running)
        XCTAssertEqual(monitor.leds, NetMonitor.allBlack)
    }

    /// Finding 4: the G80 IP the confirmation showed is the one sent.
    func testValuePin() async throws {
        let wire = Wire(), app = usb(wire)
        app.g80.form.ip = "127.0.0.5"
        let operation = try XCTUnwrap(app.g80.prepareWrite(.ip))
        XCTAssertEqual(operation.confirmationDetail, "IP: 127.0.0.5")
        app.g80.form.ip = "127.0.0.7"
        app.g80.run(operation)
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(wire.writes.last?.hasSuffix("7F 00 00 05") == true, "\(wire.writes)")
    }

    /// Finding 2: a confirmed G80 interface test or timed send never follows a network host
    /// change made by a POS Set New IP that was running when it was confirmed.
    func testHeldSetIPChangesG80() async throws {
        for i in 1...2 {
            let wire = Wire(), app = net(wire), signal = Signal()
            wire.openHook = { label in if label.hasSuffix(":4000") { await signal.wait() } }
            let setIP = try XCTUnwrap(app.pos.prepareNewIP())
            let set = Task { await app.pos.setNewIP(setIP, ignoreSubnet: true) }
            _ = await eventually { !wire.posTargets.isEmpty }
            app.choose(.g80)
            app.g80.tests = []
            app.g80.editor = "K"
            app.g80.interval = "20"
            let confirmed = try XCTUnwrap(i == 1 ? app.g80.prepare(.interfaceTest([])) : app.g80.prepareTimedSend())
            XCTAssertEqual(confirmed.destination, .tcp(host: "127.0.0.1", port: 9100, connectTimeout: .seconds(2)))
            app.g80.run(confirmed)
            let waiting = await eventually { app.gate.waiting == 1 }
            XCTAssertTrue(waiting)
            await signal.fire()
            await set.value
            XCTAssertEqual(app.pos.settings.printerIP, "127.0.0.2")
            _ = await eventually(.milliseconds(150)) { wire.writes.count > 1 }
            await app.g80.stopAll()
            XCTAssertFalse(wire.writes.contains { $0.contains("127.0.0.2:9100") }, "\(wire.events)")
        }
    }

    /// Finding 5: admin writes queued in the POS link are refused when the window closes.
    func testQueuedAdminVsOrdinary() async throws {
        let wire = Wire(), app = net(wire), signal = Signal()
        wire.openHook = { label in if label.hasSuffix(":9100") { await signal.wait() } }
        let send = Task { await app.pos.send(Data([0x11])) }
        _ = await eventually { !wire.posTargets.isEmpty }
        let ordinary = Task { await app.pos.send(Data([0x22])) }
        let admin = Task { await app.pos.setNewID() }
        let queued = await eventually { await app.dispatch.posQueuedCalls >= 3 }
        XCTAssertTrue(queued)
        app.windowClosed()
        await signal.fire()
        await app.windowLifecycleSettled()
        _ = await send.value
        _ = await ordinary.value
        await admin.value
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix(" 22") }, "\(wire.events)")
        XCTAssertFalse(wire.writes.contains { $0.contains(":4000") }, "\(wire.events)")
    }

    func testHex() throws {
        func record(_ address: Int, _ length: Int) -> String {
            var bytes = [UInt8(length), UInt8(address >> 8), UInt8(address & 255), 0] + [UInt8](repeating: 1, count: length)
            bytes.append(0 &- bytes.reduce(UInt8(0), &+))
            return ":" + bytes.map { String(format: "%02X", $0) }.joined()
        }
        let start = ":020000040800F2\n", end = "\n:00000001FF"
        let good = try Firmware(hex: start + record(0x4000, 31) + end)
        XCTAssertEqual(good.startAddress, 0x0800_4000)
        XCTAssertEqual(good.bytes.count, 31)
        XCTAssertThrowsError(try Firmware(hex: start + record(0x4001, 16) + end)) {
            XCTAssertEqual($0 as? FirmwareFileError, .startAddress(found: 0x0800_4001, expected: 0x0800_4000))
        }
        XCTAssertThrowsError(try Firmware(hex: ":02000004FFFFFC\n" + record(0xFFF0, 17) + end)) {
            XCTAssertEqual($0 as? FirmwareFileError, .addressOverflow(line: 2))
        }
    }

    /// Finding 1: a setter accepted right after the printer changed never sends the value
    /// read from the previous printer; the form is cleared at once.
    func testRowImmediatelyFollowingDiscoveryChange() async throws {
        let wire = Wire(), app = usb(wire)
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.g80.form.selected = [.ip]
        app.g80.readSelected()
        _ = await eventually { !app.g80.busy }
        XCTAssertEqual(app.g80.form.ip, "127.0.0.13")
        app.detect.apply([printerB])
        XCTAssertEqual(app.g80.form.ip, "", "cleared synchronously")
        if let operation = app.g80.prepareWrite(.ip) { app.g80.run(operation) }
        _ = await eventually { !app.g80.busy }
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("usb 01200000") && $0.hasSuffix("7F 00 00 0D") }, "\(wire.writes)")
    }

    /// Finding 6: a late identity reply from A never fills B's screen.
    func testLateIdentity() async throws {
        let wire = Wire(), app = usb(wire), signal = Signal()
        app.selectUSB(USBAutoDetect.anyPrinter)
        wire.respond = { data in
            if data == G80.live { return Data([0x1F, 0x1B, 0x1F, 0x48, 0x46, 0x10, 0x04, 0x00, 0x3F]) }
            if data == G80.identity { return Data(count: 8) + Data("OLD".utf8) + Data(count: 59) }
            return nil
        }
        wire.openHook = { label in if label.hasPrefix("usb 011") { await signal.wait() } }
        app.g80.identify()
        let opening = await eventually { wire.deviceTargets.count == 1 }
        XCTAssertTrue(opening)
        app.detect.apply([printerB])
        app.g80.destinationMayHaveChanged()
        await signal.fire()
        _ = await eventually { !app.g80.busy }
        XCTAssertTrue(app.g80.serial.isEmpty, app.g80.serial)
    }

    /// Finding 4: Net Settings sends the address its confirmation showed, even after an
    /// INI import changed the sheet's value.
    func testNetworkSettingsAfterReimport() async throws {
        let wire = Wire(), app = net(wire)
        app.pos.settings.net.ip = "127.0.0.11"
        let operation = try XCTUnwrap(app.pos.prepareNet(detail: { $0.ip }) { try $0.setIPCommand() })
        XCTAssertEqual(operation.confirmationDetail, "127.0.0.11")
        var imported = app.pos.settings
        imported.net.ip = "127.0.0.12"
        XCTAssertTrue(app.importSettings(try imported.fileData()))
        await app.pos.run(operation)
        XCTAssertFalse(wire.writes.contains { $0.hasSuffix("7F 00 00 0C") }, "\(wire.writes)")
        XCTAssertTrue(wire.writes.contains { $0.hasSuffix("7F 00 00 0B") }, "\(wire.writes)")
    }

    /// Finding 4: a console send prepared for A never goes to B after a reconnect.
    func testConsoleReconnect() async throws {
        let wire = Wire(), app = usb(wire)
        await app.connectConsole()
        let operation = try XCTUnwrap(app.prepareConsoleSend(Data([0x55])))
        await app.disconnectConsole()
        app.selectUSB(printerB.id)
        await app.connectConsole()
        await app.runConsole(operation)
        await app.disconnectConsole()
        XCTAssertTrue(wire.writes.isEmpty, "\(wire.writes)")
    }

    /// Finding 3: a replacement bootloader that looks identical is never flashed. Without a
    /// registry identity nothing is flashed at all; with one, only that very attach is.
    func testHIDReplaced() async throws {
        let wire = Wire(), app = usb(wire)
        func fake(_ entry: UInt64?) -> HIDPrinter {
            HIDPrinter(vendorID: 0x28E9, productID: 0x28B, locationID: 0x0110_0000, product: "GD32", usagePage: nil,
                       usage: nil, inputSize: 65, outputSize: 65, registryEntryID: entry)
        }
        let firmware = try Firmware(binary: Data([0xAA]))
        let block = Array(firmware.blocks()).last
        wire.respond = { data in
            if data == Data([1]) { return Data([0]) }
            if data == firmware.erase { return Data([1]) }
            if data == block { return Data([2]) }
            return nil
        }
        app.dispatch.hidTransport = { (_: HIDPrinter) in FakeTransport(label: "replacement", wire: wire) }
        app.g80.updaterDelay = { _ in }

        // As the reviewer probed it: two devices with nothing to tell them apart.
        let (aDevice, bDevice) = (fake(nil), fake(nil))
        app.dispatch.hidDiscover = { [bDevice] }
        _ = app.g80.flash(firmware, to: aDevice)
        _ = await eventually { !app.g80.flashing }
        XCTAssertTrue(wire.writes.isEmpty, "\(wire.events)")

        // The same port, another attach.
        let (first, replacement) = (fake(1), fake(2))
        app.dispatch.hidDiscover = { [replacement] }
        _ = app.g80.flash(firmware, to: first)
        _ = await eventually { !app.g80.flashing }
        XCTAssertTrue(wire.writes.isEmpty, "\(wire.events)")
    }

    /// Finding 1: a read of B that finishes after A attached below it under Any printer is
    /// not recorded under A, and Write selected never writes B's IP to A.
    func testReadSourceAfterAttach() async throws {
        let wire = Wire(), app = usb(wire)
        app.detect.apply([printerB])
        app.selectUSB(USBAutoDetect.anyPrinter)
        app.g80.form.selected = [.ip]
        // An explicit barrier: the read stops where its transport gets the log, and the test
        // checks it got there before changing the printer.
        let barrier = Barrier()
        wire.logHook = { _ in barrier.block() }
        app.g80.readSelected()
        let reached = await eventually { barrier.entered }
        XCTAssertTrue(reached, "the read reached its suspension point")
        XCTAssertEqual(wire.logged.count, 1)
        app.detect.apply([printerA, printerB])
        XCTAssertEqual(app.resolveUSB(), printerA)
        barrier.release()
        let read = await eventually { !app.g80.busy }
        XCTAssertTrue(read)
        XCTAssertFalse(app.g80.canWriteSelected, "\(app.g80.sources)")
        app.g80.writeSelected()
        let written = await eventually { !app.g80.busy }
        XCTAssertTrue(written)
        XCTAssertFalse(wire.writes.contains { $0.hasPrefix("usb 01100000") && $0.hasSuffix("7F 00 00 0D") }, "\(wire.events)")
    }
}
