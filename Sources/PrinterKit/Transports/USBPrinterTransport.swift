import Foundation
import IOUSBHost

/// A printer-class interface, identified by its location and interface number.
public struct USBPrinter: Sendable, Hashable, Identifiable {
    /// USB vendor number.
    public let vendorID: UInt16
    /// USB product number.
    public let productID: UInt16
    /// USB serial string if supplied.
    public let serialNumber: String?
    /// Product descriptor if available.
    public let product: String?
    /// Manufacturer descriptor if available.
    public let manufacturer: String?
    /// macOS USB location (port topology).
    public let locationID: UInt32
    /// Interface on a composite device.
    public let interfaceNumber: UInt8
    /// The device's USB session ID, which increases with each attach. Nil when the
    /// registry does not report it.
    public let sessionID: UInt64?
    /// The interface's I/O Registry entry ID. A registry entry lives for one attach, so it
    /// identifies the attach when the device reports no ``sessionID``.
    public let registryEntryID: UInt64?
    /// Framing of the interface's published descriptor. A unidirectional interface accepts
    /// writes only; opening still prefers a bidirectional alternate setting when one exists.
    public let framing: USBPrinterFraming
    /// Stable for this port and interface.
    public var id: String { String(format: "%08X/%d", locationID, interfaceNumber) }
    /// Whether this attach can be told apart from any other on the same port and interface:
    /// the device reported a session ID or the registry an entry ID.
    public var hasAttachIdentity: Bool { sessionID != nil || registryEntryID != nil }
    /// Product and location suitable for device pickers.
    public var displayName: String {
        (product ?? String(format: "%04X:%04X", vendorID, productID)) + " · " + id
    }

    /// Describe a printer from known descriptor values, for example in tests.
    public init(vendorID: UInt16, productID: UInt16, serialNumber: String? = nil, product: String? = nil,
                manufacturer: String? = nil, locationID: UInt32, interfaceNumber: UInt8 = 0, sessionID: UInt64? = nil,
                registryEntryID: UInt64? = nil, framing: USBPrinterFraming = .bidirectional) {
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.product = product
        self.manufacturer = manufacturer
        self.locationID = locationID
        self.interfaceNumber = interfaceNumber
        self.sessionID = sessionID
        self.registryEntryID = registryEntryID
        self.framing = framing
    }

    /// Only plain printer interfaces (class 7, subclass 1, protocol 1 or 2) are listed; IPP
    /// over USB and other framings are left alone. See ``USBInterfaceSelection``.
    fileprivate init?(_ service: io_service_t) {
        guard let cls = Registry.number(service, "bInterfaceClass")?.uint8Value,
              let subclass = Registry.number(service, "bInterfaceSubClass")?.uint8Value,
              let proto = Registry.number(service, "bInterfaceProtocol")?.uint8Value,
              let framing = USBInterfaceSelection.framing(class: cls, subclass: subclass, protocol: proto),
              let location = Registry.number(service, "locationID") else { return nil }
        self.framing = framing
        locationID = location.uint32Value
        interfaceNumber = Registry.number(service, "bInterfaceNumber")?.uint8Value ?? 0
        vendorID = Registry.number(service, "idVendor")?.uint16Value ?? 0
        productID = Registry.number(service, "idProduct")?.uint16Value ?? 0
        serialNumber = Registry.property(service, "USB Serial Number")
        product = Registry.property(service, "USB Product Name")
        manufacturer = Registry.property(service, "USB Vendor Name")
        sessionID = Registry.number(service, "sessionID")?.uint64Value
        var entry: UInt64 = 0
        registryEntryID = IORegistryEntryGetRegistryEntryID(service, &entry) == KERN_SUCCESS ? entry : nil
    }
}

/// Direct bulk I/O on a printer-class IOUSBHostInterface.
public actor USBPrinterTransport: ChannelBackedTransport {
    /// Requested port or wildcard.
    public nonisolated let endpoint: TransportEndpoint
    private let match: Match
    private let requestExclusive: Bool
    let runner = ChannelRunner(label: "PrinterKit.USB")
    var log: TrafficLog?

    /// Which registry interface an open accepts.
    public struct Match: Sendable, Equatable {
        /// Required port, or nil for any.
        public let locationID: UInt32?
        /// Required interface, or nil for any.
        public let interfaceNumber: UInt8?
        /// Required USB session ID, or nil.
        public let sessionID: UInt64?
        /// Required registry entry ID, or nil.
        public let registryEntryID: UInt64?
        /// True when one attach is required: then an attach identity must be known, and a
        /// match without one accepts nothing.
        public let pinned: Bool

        /// Match by port and interface, and by attach when an ID is given. Nil location and
        /// interface accept the first printer.
        public init(locationID: UInt32?, interfaceNumber: UInt8?, sessionID: UInt64? = nil,
                    registryEntryID: UInt64? = nil) {
            self.locationID = locationID
            self.interfaceNumber = interfaceNumber
            self.sessionID = sessionID
            self.registryEntryID = registryEntryID
            pinned = false
        }

        /// Match exactly this discovered attach. Without a session or registry entry ID it
        /// accepts nothing, because another device on the same port could not be told apart.
        public init(printer: USBPrinter) {
            locationID = printer.locationID
            interfaceNumber = printer.interfaceNumber
            sessionID = printer.sessionID
            registryEntryID = printer.registryEntryID
            pinned = true
        }

        /// Whether opening may use `item`.
        public func accepts(_ item: USBPrinter) -> Bool {
            if pinned && sessionID == nil && registryEntryID == nil { return false }
            return (locationID == nil || locationID == item.locationID)
                && (interfaceNumber == nil || interfaceNumber == item.interfaceNumber)
                && (sessionID == nil || sessionID == item.sessionID)
                && (registryEntryID == nil || registryEntryID == item.registryEntryID)
        }
    }

    /// Nil location selects the first openable printer. A session or registry entry ID pins
    /// one attach of a device: if another device now sits on that port, opening fails with
    /// ``TransportError/deviceNotFound(_:)``. If explicitly requested, retry busy interfaces
    /// with deviceSeize (ask the owner to release).
    public init(locationID: UInt32? = nil, interfaceNumber: UInt8? = nil, sessionID: UInt64? = nil,
                registryEntryID: UInt64? = nil, requestExclusive: Bool = false) {
        self.init(Match(locationID: locationID, interfaceNumber: interfaceNumber, sessionID: sessionID,
                        registryEntryID: registryEntryID), requestExclusive: requestExclusive)
    }

    /// Open exactly this discovered printer: its port, interface and attach. A printer with
    /// neither a session ID nor a registry entry ID is never opened.
    public init(printer: USBPrinter) {
        self.init(Match(printer: printer), requestExclusive: false)
    }

    private init(_ match: Match, requestExclusive: Bool) {
        self.match = match
        self.requestExclusive = requestExclusive
        let id = match.locationID.map { String(format: "%08X", $0) } ?? "*"
        endpoint = TransportEndpoint(kind: .usb, id: id, displayName: "USB " + id)
    }

    /// Enumerate printer interfaces (class 7, subclass 1, protocol 1 or 2) without claiming them.
    public static func discover() async throws -> [USBPrinter] {
        var items: [USBPrinter] = []
        try Registry.visit("IOUSBHostInterface") { service in
            if let item = USBPrinter(service) { items.append(item) }
            return false
        }
        return items.sorted { $0.id < $1.id }
    }

    /// An initial list and subsequent snapshots after USB arrival or removal.
    public static func devices() -> AsyncStream<[USBPrinter]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached {
                var previous: [USBPrinter]?
                for await _ in USBNotifications.changes() {
                    if let list = try? await discover(), list != previous {
                        continuation.yield(list)
                        previous = list
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Acquire a matching interface with bulk OUT and, when available, bulk IN.
    public func open() async throws {
        let match = match, exclusive = requestExclusive, id = endpoint.id
        try await runner.open { flag in
            var result: USBChannel?
            var failure = TransportError.deviceNotFound(id)
            try Registry.visit("IOUSBHostInterface") { service in
                try flag.check()
                guard let item = USBPrinter(service), match.accepts(item) else { return false }
                do {
                    result = try USBChannel(service, exclusive: exclusive)
                    return true
                } catch let error as TransportError { failure = error }
                return false
            }
            guard let result else { throw failure }
            return result
        }
    }
}

private final class USBChannel: ByteChannel {
    let interface: IOUSBHostInterface
    let output: IOUSBHostPipe
    let input: IOUSBHostPipe?
    private var pending = Data()

    private static func acquire(_ service: io_service_t, options: IOUSBHostObjectInitOptions) throws -> IOUSBHostInterface {
        do {
            return try IOUSBHostInterface(__ioService: service, options: options, queue: nil, interestHandler: nil)
        } catch {
            throw ioKitError(Int32(truncatingIfNeeded: (error as NSError).code), "USB")
        }
    }

    init(_ service: io_service_t, exclusive: Bool) throws {
        let host: IOUSBHostInterface
        do { host = try Self.acquire(service, options: []) }
        catch TransportError.deviceBusy where exclusive {
            host = try Self.acquire(service, options: .deviceSeize)
        }
        do {
            // Pick the alternate setting from the whole configuration: bidirectional first,
            // then unidirectional; never IPP over USB or unknown framings.
            let configuration = host.configurationDescriptor
            let total = Int(UInt16(littleEndian: configuration.pointee.wTotalLength))
            let descriptor = Data(bytes: UnsafeRawPointer(configuration), count: total)
            let current = host.interfaceDescriptor.pointee
            guard let chosen = USBInterfaceSelection.choose(USBInterfaceSelection.alternates(configuration: descriptor),
                                                            interfaceNumber: current.bInterfaceNumber),
                  let out = chosen.bulkOut else { throw TransportError.unsupported("USB printer interface") }
            if chosen.alternateSetting != current.bAlternateSetting {
                try host.selectAlternateSetting(Int(chosen.alternateSetting))
            }
            interface = host
            output = try host.copyPipe(withAddress: Int(out))
            input = try chosen.bulkIn.map { try host.copyPipe(withAddress: Int($0)) }
        } catch {
            host.destroy()
            if let e = error as? TransportError { throw e }
            throw ioKitError(Int32(truncatingIfNeeded: (error as NSError).code), "USB endpoint")
        }
    }

    private func transfer(_ pipe: IOUSBHostPipe, _ data: NSMutableData, _ timeout: TimeInterval) throws -> Int {
        var n = 0
        do {
            try pipe.__sendIORequest(with: data, bytesTransferred: &n, completionTimeout: max(0.001, timeout))
        } catch {
            let code = Int32(truncatingIfNeeded: (error as NSError).code)
            // Some drivers use the legacy kIOUSBTransactionTimeout.
            if code != kIOReturnTimeout && code != Int32(bitPattern: 0xe0004051) { throw ioKitError(code, "USB bulk") }
        }
        guard (0...data.length).contains(n) else { throw TransportError.ioError(code: -1, message: "USB length") }
        return n
    }

    func writeSome(_ buffer: UnsafeRawBufferPointer, timeout: TimeInterval, flag: CancellationFlag) throws -> Int {
        try transfer(output, NSMutableData(bytes: buffer.baseAddress, length: min(65536, buffer.count)), min(ioSlice, timeout))
    }

    func readSome(into buffer: UnsafeMutableRawBufferPointer, timeout: TimeInterval) throws -> Int {
        guard let input else { throw TransportError.writeOnly("USB") }
        if pending.isEmpty {
            // Never ask for less than one packet. Preserve surplus for the next call.
            let bytes = NSMutableData(length: 1024)!
            let n = try transfer(input, bytes, timeout)
            pending = Data(bytes: bytes.bytes, count: n)
        }
        let n = min(buffer.count, pending.count)
        pending.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: n)
        pending.removeFirst(n)
        return n
    }

    func discardInput() throws {
        pending.removeAll()
        guard let input else { return }
        let bytes = NSMutableData(length: 1024)!
        for _ in 0..<8 {
            if try transfer(input, bytes, 0.005) == 0 { break }
        }
    }

    func closeChannel() { interface.destroy() }
}

/// Registration, callbacks and shutdown all run on the same queue. Termination
/// retains the observer through teardown, so the C context is valid until then.
private final class USBNotifications: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PrinterKit.USB.events")
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private let continuation: AsyncStream<Void>.Continuation

    private init(_ continuation: AsyncStream<Void>.Continuation) {
        self.continuation = continuation
    }

    static func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observer = USBNotifications(continuation)
            observer.queue.async { observer.start() }
            continuation.onTermination = { _ in observer.queue.async { observer.stop() } }
        }
    }

    private func start() {
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { continuation.yield(); continuation.finish(); return }
        IONotificationPortSetDispatchQueue(port, queue)
        for name in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let status = IOServiceAddMatchingNotification(port, name, IOServiceMatching("IOUSBHostInterface"),
                { context, iterator in
                    guard let context else { return }
                    let observer = Unmanaged<USBNotifications>.fromOpaque(context).takeUnretainedValue()
                    observer.drain(iterator)
                }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
            guard status == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            drain(iterator)
        }
        continuation.yield()
        if iterators.isEmpty { continuation.finish() }
    }

    private func drain(_ iterator: io_iterator_t) {
        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            IOObjectRelease(entry)
        }
        continuation.yield()
    }

    private func stop() {
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }
}
