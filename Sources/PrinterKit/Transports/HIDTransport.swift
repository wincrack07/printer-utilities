import Foundation
import IOKit.hid

/// Descriptor summary from IOHIDManager, without opening any device.
public struct HIDPrinter: Sendable, Hashable {
    /// Vendor identifier.
    public let vendorID: Int
    /// Product identifier.
    public let productID: Int
    /// USB location if supplied.
    public let locationID: UInt32?
    /// Product name from the device.
    public let product: String?
    /// Primary HID usage page.
    public let usagePage: Int?
    /// Primary HID usage.
    public let usage: Int?
    /// Largest input report in bytes.
    public let inputSize: Int
    /// Largest output report in bytes.
    public let outputSize: Int
    /// The device's I/O Registry entry ID. An entry lives for one attach, so it tells a
    /// replacement with identical descriptors on the same port apart. Nil when unknown.
    public let registryEntryID: UInt64?

    /// A device description, for tests and fixtures.
    public init(vendorID: Int, productID: Int, locationID: UInt32?, product: String?, usagePage: Int?,
                usage: Int?, inputSize: Int, outputSize: Int, registryEntryID: UInt64? = nil) {
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.product = product
        self.usagePage = usagePage
        self.usage = usage
        self.inputSize = inputSize
        self.outputSize = outputSize
        self.registryEntryID = registryEntryID
    }

    fileprivate init(_ device: IOHIDDevice) {
        func number(_ key: String) -> NSNumber? { IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber }
        vendorID = number(kIOHIDVendorIDKey)?.intValue ?? 0
        productID = number(kIOHIDProductIDKey)?.intValue ?? 0
        locationID = number(kIOHIDLocationIDKey)?.uint32Value
        product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        usagePage = number(kIOHIDPrimaryUsagePageKey)?.intValue
        usage = number(kIOHIDPrimaryUsageKey)?.intValue
        inputSize = number(kIOHIDMaxInputReportSizeKey)?.intValue ?? 0
        outputSize = number(kIOHIDMaxOutputReportSizeKey)?.intValue ?? 0
        var entry: UInt64 = 0
        registryEntryID = IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &entry) == KERN_SUCCESS
            ? entry : nil
    }
}

/// HID matching dictionary. Defaults to the G80 GD32 bootloader.
public struct HIDMatch: Sendable {
    /// Match these identifiers and optionally narrow by usage and physical port.
    public init(vendorID: UInt16 = 0x28e9, productID: UInt16 = 0x028b,
                usagePage: UInt16? = nil, usage: UInt16? = nil, locationID: UInt32? = nil) {
        filters = [kIOHIDVendorIDKey: Int(vendorID), kIOHIDProductIDKey: Int(productID)]
        filters[kIOHIDDeviceUsagePageKey] = usagePage.map(Int.init)
        filters[kIOHIDDeviceUsageKey] = usage.map(Int.init)
        filters[kIOHIDLocationIDKey] = locationID.map(Int.init)
    }
    fileprivate var filters: [String: Int]

    fileprivate func devices() -> [IOHIDDevice] {
        let manager = IOHIDManagerCreate(nil, IOHIDManagerOptions.independentDevices.rawValue)
        IOHIDManagerSetDeviceMatching(manager, filters as CFDictionary)
        guard let set = IOHIDManagerCopyDevices(manager) else { return [] }
        return Array((set as NSSet).compactMap { $0 as! IOHIDDevice? })
    }
}

/// One HID connection. Payloads exclude the report ID. Report sizes include
/// the ID byte for numbered reports. Use report methods for firmware transactions.
public actor HIDTransport: ChannelBackedTransport {
    /// Selected vendor/product identifiers.
    public nonisolated let endpoint: TransportEndpoint
    let runner = ChannelRunner(label: "PrinterKit.HID")
    var log: TrafficLog?
    private let make: @Sendable () throws -> HIDChannel

    /// Default report ID 1 and size 64 permit one opcode and 62 firmware bytes.
    public init(match: HIDMatch = .init(), reportID: UInt8 = 1, reportSize: Int = 64) {
        let name = String(format: "%04X:%04X", match.filters[kIOHIDVendorIDKey]!, match.filters[kIOHIDProductIDKey]!)
        self.init(name: name) {
            guard let device = match.devices().first else { throw TransportError.deviceNotFound("HID") }
            return try HIDChannel(device, reportID, reportSize)
        }
    }

    /// Open exactly this attach of a discovered device: the one whose registry entry ID is
    /// `device.registryEntryID`. Opening fails with ``TransportError/deviceNotFound(_:)`` when
    /// that attach is gone, even if an identical device took its place, and always when the
    /// description carries no registry entry ID.
    public init(device: HIDPrinter, reportID: UInt8 = 1, reportSize: Int) {
        let match = HIDMatch(vendorID: UInt16(truncatingIfNeeded: device.vendorID),
                             productID: UInt16(truncatingIfNeeded: device.productID), locationID: device.locationID)
        let name = String(format: "%04X:%04X", device.vendorID, device.productID)
        let entry = device.registryEntryID
        self.init(name: name) {
            guard let entry, let found = match.devices().first(where: { HIDPrinter($0).registryEntryID == entry }) else {
                throw TransportError.deviceNotFound("HID")
            }
            return try HIDChannel(found, reportID, reportSize)
        }
    }

    /// Attach a channel built by `make`, such as a simulated device in tests.
    init(name: String, make: @escaping @Sendable () throws -> HIDChannel) {
        self.make = make
        endpoint = TransportEndpoint(kind: .hid, id: name, displayName: "HID " + name)
    }

    /// Enumerate matching devices and inspect report lengths.
    public static func discover(_ match: HIDMatch = .init()) async -> [HIDPrinter] {
        match.devices().map(HIDPrinter.init)
    }

    /// Open the first matching device and subscribe to input reports.
    public func open() async throws {
        let make = self.make
        try await runner.open { _ in try make() }
    }

    /// Build one zero-filled output report. Reject oversized payloads without truncation.
    public static func report(_ payload: Data, id: UInt8, size: Int) throws -> Data {
        guard (1...65536).contains(size), payload.count + (id == 0 ? 0 : 1) <= size else {
            throw TransportError.invalidParameter("HID report size")
        }
        return ((id == 0 ? Data() : Data([id])) + payload).fixedLength(size)
    }

    /// Write one numbered or unnumbered output report with explicit wire size.
    public func setOutputReport(_ payload: Data, id: UInt8, size: Int, timeout: Duration) async throws {
        let data = try Self.report(payload, id: id, size: size)
        let log = self.log
        try await runner.run { channel, flag in
            try (channel as! HIDChannel).send(data, id, timeout.timeInterval, flag)
            log?.record(.sent, data)
        }
    }

    /// Consume the next interrupt input report with this ID. Returns its payload
    /// without the ID. Size is an upper bound, so short replies are preserved.
    public func getInputReport(id: UInt8, size: Int, timeout: Duration) async throws -> Data {
        let log = self.log
        return try await runner.run { channel, flag in
            guard (1...65536).contains(size) else { throw TransportError.invalidParameter("HID report size") }
            let deadline = Deadline(timeout.timeInterval)
            let hid = channel as! HIDChannel
            while deadline.remaining > 0 {
                try flag.check()
                if let data = try hid.inbox.take(id, min(ioSlice, deadline.remaining)) {
                    let data = data.report
                    guard data.count <= size, id == 0 || data.first == id else { throw TransportError.invalidParameter("HID input") }
                    log?.record(.received, data)
                    return Data(data.dropFirst(id == 0 ? 0 : 1))
                }
            }
            throw TransportError.timeout(operation: .read, expected: size, count: 0, transferred: Data())
        }
    }

    /// Consume the next interrupt input report whatever its ID, as bootloader
    /// hosts that ignore the ID do. Returns the payload without the leading ID
    /// byte of a numbered report. Size is an upper bound for the whole report.
    public func getNextInputReport(size: Int, timeout: Duration) async throws -> Data {
        let log = self.log
        return try await runner.run { channel, flag in
            guard (1...65536).contains(size) else { throw TransportError.invalidParameter("HID report size") }
            let deadline = Deadline(timeout.timeInterval)
            let hid = channel as! HIDChannel
            while deadline.remaining > 0 {
                try flag.check()
                if let data = try hid.inbox.take(nil, min(ioSlice, deadline.remaining)) {
                    guard data.report.count <= size else { throw TransportError.invalidParameter("HID input") }
                    log?.record(.received, data.report)
                    return data.payload
                }
            }
            throw TransportError.timeout(operation: .read, expected: size, count: 0, transferred: Data())
        }
    }
}

/// One input report as delivered by the IOKit callback. A numbered report
/// starts with its ID byte, an unnumbered report (ID 0) has none.
struct HIDInputReport: Equatable {
    let id: UInt32
    let report: Data
    /// The report without its ID byte.
    var payload: Data { Data(report.dropFirst(id == 0 ? 0 : 1)) }
}

/// Input reports queued by the IOKit callback until a reader takes them.
final class HIDInbox: @unchecked Sendable {
    let buffer: UnsafeMutablePointer<UInt8>
    private let condition = NSCondition()
    private var reports: [HIDInputReport] = []
    private var removed = false

    init(_ count: Int) { buffer = .allocate(capacity: count) }
    deinit { buffer.deallocate() }

    func receive(_ id: UInt32, _ report: Data?) {
        condition.lock(); defer { condition.unlock() }
        if let report {
            if reports.count == 256 { reports.removeFirst() }
            reports.append(HIDInputReport(id: id, report: report))
        } else { removed = true }
        condition.broadcast()
    }

    func clear() {
        condition.lock(); defer { condition.unlock() }
        reports.removeAll()
    }

    /// Take the oldest report with this ID, or with any ID when `id` is nil.
    func take(_ id: UInt8?, _ timeout: TimeInterval) throws -> HIDInputReport? {
        condition.lock(); defer { condition.unlock() }
        let matches = { (report: HIDInputReport) in id.map { report.id == $0 } ?? true }
        if !removed && !reports.contains(where: matches) {
            condition.wait(until: Date().addingTimeInterval(timeout))
        }
        if let i = reports.firstIndex(where: matches) { return reports.remove(at: i) }
        if removed { throw TransportError.disconnected }
        return nil
    }
}

/// A HID connection. The device-facing half is injected so the report
/// handling can run against a simulated device.
final class HIDChannel: ByteChannel {
    let inbox: HIDInbox
    let id: UInt8
    let size: Int
    let maximum: Int
    private let setReport: @Sendable (Data, UInt8) -> IOReturn
    private let cancel: (DispatchQueue) -> Void
    private let output = DispatchQueue(label: "PrinterKit.HID.output")
    private var pending = Data()
    private var failed = false
    var usable: Bool { !failed }

    /// `setReport` performs one blocking output report. `cancel` releases the
    /// device after the reports already queued on the given output queue.
    init(inbox: HIDInbox, id: UInt8, size: Int, maximum: Int,
         setReport: @escaping @Sendable (Data, UInt8) -> IOReturn,
         cancel: @escaping (DispatchQueue) -> Void = { _ in }) {
        self.inbox = inbox
        self.id = id
        self.size = size
        self.maximum = maximum
        self.setReport = setReport
        self.cancel = cancel
    }

    convenience init(_ device: IOHIDDevice, _ id: UInt8, _ size: Int) throws {
        let info = HIDPrinter(device)
        guard (1...65536).contains(info.inputSize), (1...65536).contains(size),
              size > (id == 0 ? 0 : 1), size <= info.outputSize else {
            throw TransportError.invalidParameter("HID descriptor")
        }
        let result = IOHIDDeviceOpen(device, 0)
        guard result == kIOReturnSuccess else { throw ioKitError(result, "HID") }
        let box = HIDInbox(info.inputSize)
        let context = Unmanaged.passUnretained(box).toOpaque()
        IOHIDDeviceSetDispatchQueue(device, DispatchQueue(label: "PrinterKit.HID.input"))
        IOHIDDeviceRegisterInputReportCallback(device, box.buffer, info.inputSize, { context, status, _, _, id, bytes, n in
            guard let context else { return }
            let box = Unmanaged<HIDInbox>.fromOpaque(context).takeUnretainedValue()
            box.receive(id, status == kIOReturnSuccess && n >= 0 ? Data(bytes: bytes, count: n) : nil)
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
            if let context { Unmanaged<HIDInbox>.fromOpaque(context).takeUnretainedValue().receive(0, nil) }
        }, context)
        IOHIDDeviceSetCancelHandler(device) { withExtendedLifetime(box) {} }
        IOHIDDeviceActivate(device)
        let handle = UncheckedBox(device)
        self.init(inbox: box, id: id, size: size, maximum: info.outputSize, setReport: { data, id in
            data.withUnsafeBytes { buffer in
                IOHIDDeviceSetReport(handle.value, kIOHIDReportTypeOutput, Int(id),
                                     buffer.bindMemory(to: UInt8.self).baseAddress!, data.count)
            }
        }, cancel: { output in
            IOHIDDeviceCancel(handle.value)
            output.async { IOHIDDeviceClose(handle.value, 0) }
        })
    }

    func send(_ data: Data, _ id: UInt8, _ timeout: TimeInterval, _ flag: CancellationFlag) throws {
        guard !failed else { throw TransportError.disconnected }
        guard data.count <= maximum else { throw TransportError.invalidParameter("HID output") }
        let deadline = Deadline(timeout)
        let expired = TransportError.timeout(operation: .write, expected: data.count, count: 0, transferred: Data())
        guard timeout > 0 else { throw expired }
        let completion = IOCompletion<IOReturn>()
        let setReport = self.setReport
        output.async { completion.finish(setReport(data, id)) }
        do {
            let result = try completion.wait(deadline, flag, expired)
            guard result == kIOReturnSuccess else { throw ioKitError(result, "HID output") }
        } catch {
            // Never repeat a report whose completion is uncertain.
            failed = true
            throw error
        }
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        let payload = Data(buffer.prefix(size - (id == 0 ? 0 : 1)))
        try send(HIDTransport.report(payload, id: id, size: size), id, timeout, flag)
        return payload.count
    }

    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int {
        if pending.isEmpty, let report = try inbox.take(id, timeout)?.report {
            guard id == 0 || report.first == id else { throw TransportError.invalidParameter("HID input") }
            pending = Data(report.dropFirst(id == 0 ? 0 : 1))
        }
        let n = min(buffer.count, pending.count)
        pending.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: n)
        pending.removeFirst(n)
        return n
    }

    func discardInput() { pending.removeAll(); inbox.clear() }
    func closeChannel() { cancel(output) }
}
