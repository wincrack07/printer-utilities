import Foundation

/// The operation that was running when a transport error happened.
public enum TransportOperation: String, Sendable, Codable {
    /// Acquiring a local device.
    case open
    /// Establishing a network connection.
    case connect
    /// Transmitting bytes.
    case write
    /// Receiving bytes.
    case read
    /// Waiting for discovery responses.
    case discover
}

/// Errors thrown by every PrinterKit transport.
///
/// `errorDescription` is a short sentence that can be shown to the user as is
/// (localized in English and Spanish). Use `failureReason`/`recoverySuggestion`
/// for an optional second line.
public enum TransportError: Error, Equatable, Sendable {
    /// The transport has not been opened, or it was closed.
    case notOpen
    /// No device matches the selection (unplugged, wrong location ID, wrong path).
    case deviceNotFound(String)
    /// The OS refused access (permissions, privacy prompt denied, sandbox).
    case accessDenied(String)
    /// Another process or driver holds the device (for USB printers usually the
    /// macOS printing system while it is printing a job).
    case deviceBusy(String)
    /// Opening the device failed for another reason. The string carries the OS detail.
    case openFailed(String)
    /// The operation did not finish before its deadline.
    /// `transferred` holds the bytes that did make it (partial read data, or for
    /// writes an empty Data and the count in `count`).
    case timeout(operation: TransportOperation, expected: Int, count: Int, transferred: Data)
    /// The Swift task running the operation was cancelled.
    case cancelled
    /// The device disappeared or the peer closed the connection.
    case disconnected
    /// A system call or framework call failed.
    case ioError(code: Int32, message: String)
    /// A parameter was invalid (empty selection, bad host, out-of-range value).
    case invalidParameter(String)
    /// The operation is not available for this device or on this macOS version.
    case unsupported(String)
    /// Network-level failure (refused, unreachable, DNS).
    case network(String)
    /// The device accepts data but cannot send any back, such as a unidirectional USB
    /// printer interface (protocol 1). Writes still work.
    case writeOnly(String)
}

/// A frame (``WriteOptions/frame``) ended without every byte confirmed: `sent` of `total`
/// bytes were written, then `reason` stopped the rest. The device may be waiting for the
/// missing bytes and read what follows as part of the frame.
public struct FrameInterrupted: Error, Sendable {
    /// Bytes of the frame written. Meaningless when ``deliveryUnknown``.
    public let sent: Int
    /// Bytes in the frame.
    public let total: Int
    /// Why it stopped: a transport error or the deadline, never cancellation.
    public let reason: any Error
    /// The transport cannot tell how much arrived: the first write failed after it may have
    /// handed bytes to the device, or the bytes were written but never drained.
    public let deliveryUnknown: Bool

    /// A frame that stopped after `sent` of `total` bytes.
    public init(sent: Int, total: Int, reason: any Error) {
        self.sent = sent
        self.total = total
        self.reason = reason
        deliveryUnknown = false
    }

    /// A frame of `total` bytes of which an unknown part arrived.
    public init(unknownOf total: Int, reason: any Error) {
        sent = 0
        self.total = total
        self.reason = reason
        deliveryUnknown = true
    }
}

extension FrameInterrupted: LocalizedError {
    /// Localized English or Spanish message: the printer may be waiting for the rest, then why.
    public var errorDescription: String? {
        let reason = (reason as? TransportError)?.userMessage ?? reason.localizedDescription
        return PKStrings.text("error.frameInterrupted",
                              "The transfer stopped before the printer confirmed every byte. The printer may be waiting for the rest: switch it off and on before using it.")
            + " " + reason
    }
}

extension TransportError: LocalizedError {
    /// Localized English or Spanish message suitable for a dialog.
    public var errorDescription: String? {
        switch self {
        case .notOpen:
            return PKStrings.text("error.notOpen", "The connection is not open.")
        case .deviceNotFound:
            return PKStrings.text("error.deviceNotFound", "The printer was not found.")
        case .accessDenied:
            return PKStrings.text("error.accessDenied", "macOS denied access to the device.")
        case .deviceBusy:
            return PKStrings.text("error.deviceBusy", "The device is in use by another app or by the printing system.")
        case .openFailed:
            return PKStrings.text("error.openFailed", "The connection could not be opened.")
        case .timeout(let op, _, _, _):
            switch op {
            case .read: return PKStrings.text("error.timeout.read", "The printer did not answer in time.")
            case .write: return PKStrings.text("error.timeout.write", "The printer did not accept the data in time.")
            case .connect, .open: return PKStrings.text("error.timeout.connect", "The connection timed out.")
            case .discover: return PKStrings.text("error.timeout.discover", "The search timed out.")
            }
        case .cancelled:
            return PKStrings.text("error.cancelled", "The operation was cancelled.")
        case .disconnected:
            return PKStrings.text("error.disconnected", "The printer was disconnected.")
        case .ioError:
            return PKStrings.text("error.io", "Communication with the printer failed.")
        case .invalidParameter:
            return PKStrings.text("error.invalidParameter", "A setting is not valid.")
        case .unsupported:
            return PKStrings.text("error.unsupported", "This operation is not supported.")
        case .network:
            return PKStrings.text("error.network", "The network connection failed.")
        case .writeOnly:
            return PKStrings.text("error.writeOnly", "This printer is write-only on USB. Actions that need a reply cannot run.")
        }
    }

    /// What the user can do about it, localized. Only set when there is a known remedy.
    public var recoverySuggestion: String? {
        switch self {
        case .deviceBusy:
            return PKStrings.text("error.deviceBusy.recovery",
                                  "If this printer is installed in System Settings › Printers & Scanners, remove it there or wait for its print jobs to finish, then try again.")
        default:
            return nil
        }
    }

    /// The description followed by the recovery suggestion, for a single status line.
    public var userMessage: String {
        [errorDescription, recoverySuggestion].compactMap { $0 }.joined(separator: " ")
    }

    /// The technical detail (OS error text, path, code), not localized.
    public var failureReason: String? {
        switch self {
        case .deviceNotFound(let s), .accessDenied(let s), .deviceBusy(let s), .openFailed(let s),
             .invalidParameter(let s), .unsupported(let s), .network(let s), .writeOnly(let s):
            return s.isEmpty ? nil : s
        case .ioError(let code, let message):
            return "\(message) (\(code))"
        case .timeout(let op, let expected, let count, _):
            return "\(op.rawValue): \(count) of \(expected) bytes"
        default:
            return nil
        }
    }

    /// True when the error is a timeout of any kind.
    public var isTimeout: Bool {
        if case .timeout = self { return true }
        return false
    }

    /// Builds an `.ioError` from the current `errno`.
    static func posix(_ what: String, _ code: Int32 = errno) -> TransportError {
        switch code {
        case EACCES, EPERM: return .accessDenied("\(what): \(String(cString: strerror(code)))")
        case EBUSY: return .deviceBusy("\(what): \(String(cString: strerror(code)))")
        case ENOENT, ENXIO, ENODEV: return .deviceNotFound("\(what): \(String(cString: strerror(code)))")
        case EIO, ENOTCONN, EPIPE, ECONNRESET: return .disconnected
        default: return .ioError(code: code, message: "\(what): \(String(cString: strerror(code)))")
        }
    }
}
