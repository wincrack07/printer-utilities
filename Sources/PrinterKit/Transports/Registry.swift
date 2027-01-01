import Foundation
import IOKit

/// Callers borrow each service for the duration of the closure.
enum Registry {
    static func visit(_ name: String, _ body: (io_service_t) throws -> Bool) throws {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator)
        guard result == KERN_SUCCESS else { throw ioKitError(result, name) }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            if try body(service) { break }
        }
    }

    static func property<T>(_ service: io_service_t, _ key: String) -> T? {
        let flags = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        return IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, nil, flags) as? T
    }

    static func number(_ service: io_service_t, _ key: String) -> NSNumber? {
        property(service, key)
    }
}

func ioKitError(_ result: IOReturn, _ device: String) -> TransportError {
    switch result {
    case kIOReturnExclusiveAccess, kIOReturnBusy, kIOReturnStillOpen: return .deviceBusy(device)
    case kIOReturnNotPermitted, kIOReturnNotPrivileged: return .accessDenied(device)
    case kIOReturnNoDevice, kIOReturnNotAttached, kIOReturnOffline: return .disconnected
    default: return .ioError(code: result, message: device)
    }
}

func waitForFD(_ fd: Int32, events: Int32, timeout: TimeInterval) throws -> Bool {
    var item = pollfd(fd: fd, events: Int16(events), revents: 0)
    let result = poll(&item, 1, Int32(clamping: Int(ceil(timeout * 1000))))
    if result < 0 {
        if errno == EINTR { return false }
        throw TransportError.posix("poll")
    }
    if item.revents & item.events != 0 { return true }
    if result > 0 { throw TransportError.disconnected }
    return false
}
